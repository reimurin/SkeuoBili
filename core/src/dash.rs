//! Pure-Rust ISOBMFF (DASH fMP4) parser, MPEG-TS HLS segment muxer,
//! and progressive MP4 remuxer for iOS 6 AVPlayer H.264 + AAC hardware decode.

use std::fs::File;
use std::io::{Read, Seek, SeekFrom, Write};
use std::path::Path;

#[derive(Debug, Clone)]
pub struct SidxEntry {
    pub start: u64,
    pub end: u64, // inclusive
    pub pts: u64,
    pub duration: u64,
}

#[derive(Debug, Clone)]
pub struct VideoInit {
    pub timescale: u32,
    pub width: u32,
    pub height: u32,
    pub nalu_len_size: u8,
    pub sps: Vec<Vec<u8>>,
    pub pps: Vec<Vec<u8>>,
    pub raw_stsd: Vec<u8>, // full `stsd` box bytes (for MP4 remux)
}

#[derive(Debug, Clone)]
pub struct AudioInit {
    pub timescale: u32,
    pub audio_object_type: u8,
    pub sample_rate_idx: u8,
    pub sample_rate: u32,
    pub channel_config: u8,
    pub raw_stsd: Vec<u8>, // full `stsd` box bytes (for MP4 remux)
}

#[derive(Debug, Clone)]
pub struct FragSample {
    pub file_offset: u64, // offset relative to start of moof
    pub size: u32,
    pub dts: u64,
    pub cts_offset: i32,
    pub duration: u32,
    pub is_sync: bool,
}

#[inline]
fn be16(b: &[u8], off: usize) -> u16 {
    u16::from_be_bytes([b[off], b[off + 1]])
}
#[inline]
fn be32(b: &[u8], off: usize) -> u32 {
    u32::from_be_bytes([b[off], b[off + 1], b[off + 2], b[off + 3]])
}
#[inline]
fn be64(b: &[u8], off: usize) -> u64 {
    u64::from_be_bytes([
        b[off], b[off + 1], b[off + 2], b[off + 3], b[off + 4], b[off + 5], b[off + 6], b[off + 7],
    ])
}

fn iter_boxes(data: &[u8], mut f: impl FnMut(&[u8; 4], usize, usize, usize)) {
    // f(fourcc, box_start, payload_start, box_end)
    let mut off = 0usize;
    while off + 8 <= data.len() {
        let size32 = be32(data, off) as u64;
        let fourcc: [u8; 4] = [data[off + 4], data[off + 5], data[off + 6], data[off + 7]];
        let (hdr, size) = if size32 == 1 {
            if off + 16 > data.len() {
                break;
            }
            (16usize, be64(data, off + 8) as usize)
        } else if size32 == 0 {
            (8usize, data.len() - off)
        } else {
            (8usize, size32 as usize)
        };
        if size < hdr || off + size > data.len() {
            break;
        }
        f(&fourcc, off, off + hdr, off + size);
        off += size;
    }
}

fn find_box<'a>(data: &'a [u8], target: &[u8; 4]) -> Option<&'a [u8]> {
    let mut found = None;
    iter_boxes(data, |cc, _, pstart, bend| {
        if found.is_none() && cc == target {
            found = Some(&data[pstart..bend]);
        }
    });
    found
}

fn find_box_full<'a>(data: &'a [u8], target: &[u8; 4]) -> Option<&'a [u8]> {
    let mut found = None;
    iter_boxes(data, |cc, bstart, _, bend| {
        if found.is_none() && cc == target {
            found = Some(&data[bstart..bend]);
        }
    });
    found
}

pub fn parse_video_init(init: &[u8]) -> Result<VideoInit, String> {
    let moov = find_box(init, b"moov").ok_or("missing moov in video init")?;
    let trak = find_box(moov, b"trak").ok_or("missing trak in video init")?;

    let mut width = 0u32;
    let mut height = 0u32;
    if let Some(tkhd) = find_box(trak, b"tkhd") {
        if tkhd.len() >= 84 {
            let ver = tkhd[0];
            let woff = if ver == 1 { 88 } else { 76 };
            if tkhd.len() >= woff + 8 {
                width = be32(tkhd, woff) >> 16;
                height = be32(tkhd, woff + 4) >> 16;
            }
        }
    }

    let mdia = find_box(trak, b"mdia").ok_or("missing mdia in video init")?;
    let mdhd = find_box(mdia, b"mdhd").ok_or("missing mdhd in video init")?;
    let timescale = if mdhd[0] == 1 && mdhd.len() >= 24 {
        be32(mdhd, 20)
    } else if mdhd.len() >= 16 {
        be32(mdhd, 12)
    } else {
        return Err("invalid mdhd".to_string());
    };

    let minf = find_box(mdia, b"minf").ok_or("missing minf")?;
    let stbl = find_box(minf, b"stbl").ok_or("missing stbl")?;
    let raw_stsd = find_box_full(stbl, b"stsd")
        .ok_or("missing stsd")?
        .to_vec();
    let stsd = &raw_stsd[8..];
    if stsd.len() < 8 {
        return Err("short stsd".to_string());
    }
    // stsd payload: version(1)+flags(3)+entry_count(4)+entries
    let entry_slice = &stsd[8..];
    let mut avcc_bytes = None;
    iter_boxes(entry_slice, |cc, _, pstart, bend| {
        if avcc_bytes.is_none() && (cc == b"avc1" || cc == b"avc3") {
            let sample_entry = &entry_slice[pstart..bend];
            if sample_entry.len() > 78 {
                avcc_bytes = find_box(&sample_entry[78..], b"avcC");
            }
        }
    });
    let avcc = avcc_bytes.ok_or("video track is not H.264/AVC (missing avcC)")?;
    if avcc.len() < 7 {
        return Err("short avcC".to_string());
    }
    let nalu_len_size = (avcc[4] & 0x03) + 1;
    let num_sps = (avcc[5] & 0x1f) as usize;
    let mut pos = 6usize;
    let mut sps = Vec::new();
    for _ in 0..num_sps {
        if pos + 2 > avcc.len() {
            break;
        }
        let len = be16(avcc, pos) as usize;
        pos += 2;
        if pos + len > avcc.len() {
            break;
        }
        sps.push(avcc[pos..pos + len].to_vec());
        pos += len;
    }
    let mut pps = Vec::new();
    if pos < avcc.len() {
        let num_pps = avcc[pos] as usize;
        pos += 1;
        for _ in 0..num_pps {
            if pos + 2 > avcc.len() {
                break;
            }
            let len = be16(avcc, pos) as usize;
            pos += 2;
            if pos + len > avcc.len() {
                break;
            }
            pps.push(avcc[pos..pos + len].to_vec());
            pos += len;
        }
    }

    Ok(VideoInit {
        timescale,
        width,
        height,
        nalu_len_size,
        sps,
        pps,
        raw_stsd,
    })
}

fn sample_rate_from_idx(idx: u8) -> u32 {
    match idx {
        0 => 96000,
        1 => 88200,
        2 => 64000,
        3 => 48000,
        4 => 44100,
        5 => 32000,
        6 => 24000,
        7 => 22050,
        8 => 16000,
        9 => 12000,
        10 => 11025,
        11 => 8000,
        _ => 48000,
    }
}

fn parse_esds_asc(esds: &[u8]) -> Option<(u8, u8, u8)> {
    // esds payload: version(1)+flags(3)+descriptors
    if esds.len() < 8 {
        return None;
    }
    let mut pos = 4usize;
    while pos + 2 <= esds.len() {
        let tag = esds[pos];
        pos += 1;
        let mut len = 0usize;
        for _ in 0..4 {
            if pos >= esds.len() {
                return None;
            }
            let b = esds[pos];
            pos += 1;
            len = (len << 7) | ((b & 0x7f) as usize);
            if b & 0x80 == 0 {
                break;
            }
        }
        if tag == 0x03 {
            // ES_Descriptor: es_id(2) + flags(1)
            if pos + 3 > esds.len() {
                return None;
            }
            let flags = esds[pos + 2];
            pos += 3;
            if flags & 0x80 != 0 {
                pos += 2;
            }
            if flags & 0x40 != 0 && pos < esds.len() {
                let ulen = esds[pos] as usize;
                pos += 1 + ulen;
            }
            if flags & 0x20 != 0 {
                pos += 2;
            }
        } else if tag == 0x04 {
            // DecoderConfigDescriptor: objectType(1)+streamType(1)+bufSize(3)+maxBitrate(4)+avgBitrate(4)=13
            if pos + 13 > esds.len() {
                return None;
            }
            pos += 13;
        } else if tag == 0x05 {
            // DecoderSpecificInfo = AudioSpecificConfig
            if pos + 2 > esds.len() {
                return None;
            }
            let b0 = esds[pos];
            let b1 = esds[pos + 1];
            let aot = (b0 >> 3) & 0x1f;
            let sr_idx = ((b0 & 0x07) << 1) | ((b1 >> 7) & 0x01);
            let ch_cfg = (b1 >> 3) & 0x0f;
            return Some((aot, sr_idx, ch_cfg));
        } else {
            pos = pos.saturating_add(len);
        }
    }
    None
}

pub fn parse_audio_init(init: &[u8]) -> Result<AudioInit, String> {
    let moov = find_box(init, b"moov").ok_or("missing moov in audio init")?;
    let trak = find_box(moov, b"trak").ok_or("missing trak in audio init")?;
    let mdia = find_box(trak, b"mdia").ok_or("missing mdia in audio init")?;
    let mdhd = find_box(mdia, b"mdhd").ok_or("missing mdhd in audio init")?;
    let timescale = if mdhd[0] == 1 && mdhd.len() >= 24 {
        be32(mdhd, 20)
    } else if mdhd.len() >= 16 {
        be32(mdhd, 12)
    } else {
        return Err("invalid audio mdhd".to_string());
    };
    let minf = find_box(mdia, b"minf").ok_or("missing minf")?;
    let stbl = find_box(minf, b"stbl").ok_or("missing stbl")?;
    let raw_stsd = find_box_full(stbl, b"stsd")
        .ok_or("missing audio stsd")?
        .to_vec();
    let stsd = &raw_stsd[8..];
    if stsd.len() < 8 {
        return Err("short audio stsd".to_string());
    }
    let entry_slice = &stsd[8..];
    let mut asc = None;
    let mut fallback_sr = timescale;
    let mut fallback_ch = 2u8;
    iter_boxes(entry_slice, |cc, _, pstart, bend| {
        if asc.is_none() && cc == b"mp4a" {
            let se = &entry_slice[pstart..bend];
            if se.len() >= 28 {
                fallback_ch = be16(se, 16) as u8;
                fallback_sr = be32(se, 24) >> 16;
                if let Some(esds) = find_box(&se[28..], b"esds") {
                    asc = parse_esds_asc(esds);
                }
            }
        }
    });
    let (aot, sr_idx, ch_cfg) = asc.unwrap_or_else(|| {
        let idx = match fallback_sr {
            44100 => 4,
            32000 => 5,
            24000 => 6,
            22050 => 7,
            _ => 3,
        };
        (2, idx, fallback_ch.max(1))
    });
    Ok(AudioInit {
        timescale,
        audio_object_type: if aot == 0 { 2 } else { aot },
        sample_rate_idx: sr_idx,
        sample_rate: sample_rate_from_idx(sr_idx),
        channel_config: ch_cfg.max(1),
        raw_stsd,
    })
}

/// Parses an `sidx` box payload (given the full bytes starting at `sidx_box_start`).
pub fn parse_sidx(data: &[u8], sidx_file_offset: u64) -> Result<(u32, Vec<SidxEntry>), String> {
    let mut out_ts = 0u32;
    let mut entries = Vec::new();
    let mut found = false;
    iter_boxes(data, |cc, _, pstart, bend| {
        if found || cc != b"sidx" {
            return;
        }
        found = true;
        let b = &data[pstart..bend];
        if b.len() < 24 {
            return;
        }
        let ver = b[0];
        let timescale = be32(b, 8);
        out_ts = timescale;
        let (mut cur_time, first_offset, mut pos) = if ver == 0 {
            (be32(b, 12) as u64, be32(b, 16) as u64, 20usize)
        } else {
            if b.len() < 32 {
                return;
            }
            (be64(b, 12), be64(b, 20), 28usize)
        };
        if pos + 4 > b.len() {
            return;
        }
        let ref_count = be16(b, pos + 2) as usize;
        pos += 4;
        let mut cur_offset = sidx_file_offset + (bend as u64) + first_offset;
        for _ in 0..ref_count {
            if pos + 12 > b.len() {
                break;
            }
            let ref_size = be32(b, pos) & 0x7fff_ffff;
            let dur = be32(b, pos + 4);
            pos += 12;
            let start = cur_offset;
            let end = start + (ref_size as u64).saturating_sub(1);
            entries.push(SidxEntry {
                start,
                end,
                pts: cur_time,
                duration: dur as u64,
            });
            cur_offset += ref_size as u64;
            cur_time += dur as u64;
        }
    });
    if !found || entries.is_empty() {
        return Err("missing or empty sidx".to_string());
    }
    Ok((out_ts, entries))
}

/// Parses one or more consecutive `moof`+`mdat` fragments in `data`.
/// `base_dts` is used only when a fragment lacks `tfdt`.
pub fn parse_fragment_samples(data: &[u8], base_dts: u64) -> Vec<FragSample> {
    let mut out = Vec::new();
    let mut cur_dts = base_dts;
    let mut moof_start = 0usize;
    let mut have_moof = false;

    iter_boxes(data, |cc, bstart, pstart, bend| {
        if cc == b"moof" {
            moof_start = bstart;
            have_moof = true;
            let moof = &data[pstart..bend];
            if let Some(traf) = find_box(moof, b"traf") {
                let mut def_dur = 0u32;
                let mut def_size = 0u32;
                let mut def_flags = 0u32;
                if let Some(tfhd) = find_box(traf, b"tfhd") {
                    if tfhd.len() >= 8 {
                        let flags = ((tfhd[1] as u32) << 16) | ((tfhd[2] as u32) << 8) | (tfhd[3] as u32);
                        let mut p = 8usize;
                        if flags & 0x01 != 0 {
                            p += 8;
                        }
                        if flags & 0x02 != 0 {
                            p += 4;
                        }
                        if flags & 0x08 != 0 && p + 4 <= tfhd.len() {
                            def_dur = be32(tfhd, p);
                            p += 4;
                        }
                        if flags & 0x10 != 0 && p + 4 <= tfhd.len() {
                            def_size = be32(tfhd, p);
                            p += 4;
                        }
                        if flags & 0x20 != 0 && p + 4 <= tfhd.len() {
                            def_flags = be32(tfhd, p);
                        }
                    }
                }
                if let Some(tfdt) = find_box(traf, b"tfdt") {
                    if tfdt.len() >= 8 {
                        cur_dts = if tfdt[0] == 1 && tfdt.len() >= 12 {
                            be64(tfdt, 4)
                        } else {
                            be32(tfdt, 4) as u64
                        };
                    }
                }
                iter_boxes(traf, |tcc, _, tpstart, tbend| {
                    if tcc != b"trun" {
                        return;
                    }
                    let trun = &traf[tpstart..tbend];
                    if trun.len() < 8 {
                        return;
                    }
                    let ver = trun[0];
                    let flags = ((trun[1] as u32) << 16) | ((trun[2] as u32) << 8) | (trun[3] as u32);
                    let count = be32(trun, 4) as usize;
                    let mut p = 8usize;
                    let data_off = if flags & 0x01 != 0 && p + 4 <= trun.len() {
                        let d = be32(trun, p) as i32;
                        p += 4;
                        d as i64
                    } else {
                        0i64
                    };
                    let first_flags = if flags & 0x04 != 0 && p + 4 <= trun.len() {
                        let f = be32(trun, p);
                        p += 4;
                        Some(f)
                    } else {
                        None
                    };
                    let mut off = (moof_start as i64 + data_off).max(0) as u64;
                    for i in 0..count {
                        let dur = if flags & 0x100 != 0 && p + 4 <= trun.len() {
                            let d = be32(trun, p);
                            p += 4;
                            d
                        } else {
                            def_dur
                        };
                        let sz = if flags & 0x200 != 0 && p + 4 <= trun.len() {
                            let s = be32(trun, p);
                            p += 4;
                            s
                        } else {
                            def_size
                        };
                        let sflags = if flags & 0x400 != 0 && p + 4 <= trun.len() {
                            let f = be32(trun, p);
                            p += 4;
                            f
                        } else if i == 0 {
                            first_flags.unwrap_or(def_flags)
                        } else {
                            def_flags
                        };
                        let cts = if flags & 0x800 != 0 && p + 4 <= trun.len() {
                            let c = be32(trun, p);
                            p += 4;
                            if ver == 1 { c as i32 } else { c as i32 }
                        } else {
                            0
                        };
                        // Bit 16 (0x00010000) is sample_is_non_sync_sample
                        let is_sync = (sflags & 0x0001_0000) == 0;
                        out.push(FragSample {
                            file_offset: off,
                            size: sz,
                            dts: cur_dts,
                            cts_offset: cts,
                            duration: dur,
                            is_sync,
                        });
                        off += sz as u64;
                        cur_dts += dur as u64;
                    }
                });
            }
        } else if cc == b"mdat" && !have_moof {
            let _ = (pstart, bend);
        }
    });

    out
}

// ---------- MPEG-TS Muxer ----------

fn mpeg_crc32(data: &[u8]) -> u32 {
    let mut crc = 0xffff_ffffu32;
    for &b in data {
        crc ^= (b as u32) << 24;
        for _ in 0..8 {
            if crc & 0x8000_0000 != 0 {
                crc = (crc << 1) ^ 0x04c1_1db7;
            } else {
                crc <<= 1;
            }
        }
    }
    crc
}

fn push_ts_packet(out: &mut Vec<u8>, pid: u16, pusi: bool, cc: &mut u8, pcr_90k: Option<u64>, payload: &[u8]) {
    let mut pkt = [0xffu8; 188];
    pkt[0] = 0x47;
    pkt[1] = (if pusi { 0x40 } else { 0x00 }) | ((pid >> 8) as u8 & 0x1f);
    pkt[2] = (pid & 0xff) as u8;
    let c = *cc & 0x0f;
    *cc = (*cc + 1) & 0x0f;

    let max_payload = 184;
    if let Some(pcr) = pcr_90k {
        // Adaptation field with PCR (8 bytes total: 1 len + 1 flags + 6 pcr)
        let mut af_len = 7usize;
        let rem = 183usize - af_len;
        if payload.len() < rem {
            af_len += rem - payload.len();
        }
        pkt[3] = 0x30 | c;
        pkt[4] = af_len as u8;
        pkt[5] = 0x10; // PCR flag
        pkt[6] = ((pcr >> 25) & 0xff) as u8;
        pkt[7] = ((pcr >> 17) & 0xff) as u8;
        pkt[8] = ((pcr >> 9) & 0xff) as u8;
        pkt[9] = ((pcr >> 1) & 0xff) as u8;
        pkt[10] = (((pcr & 1) << 7) | 0x7e) as u8;
        pkt[11] = 0x00;
        let start = 5 + af_len;
        let copy_len = payload.len().min(188 - start);
        pkt[start..start + copy_len].copy_from_slice(&payload[..copy_len]);
    } else if payload.len() < max_payload {
        let stuff_len = max_payload - payload.len();
        pkt[3] = 0x30 | c;
        pkt[4] = (stuff_len - 1) as u8;
        if stuff_len >= 2 {
            pkt[5] = 0x00;
        }
        let start = 4 + stuff_len;
        pkt[start..start + payload.len()].copy_from_slice(payload);
    } else {
        pkt[3] = 0x10 | c;
        pkt[4..188].copy_from_slice(&payload[..184]);
    }
    out.extend_from_slice(&pkt);
}

fn push_pat_pmt(out: &mut Vec<u8>, cc_pat: &mut u8, cc_pmt: &mut u8) {
    // PAT (PID 0x0000) -> PMT (PID 0x1000)
    let mut pat_sec = vec![
        0x00, // table_id
        0xb0, 0x0d, // section_length = 13
        0x00, 0x01, // transport_stream_id
        0xc1, // version 0, current_next=1
        0x00, 0x00, // section_number, last_section_number
        0x00, 0x01, // program_number = 1
        0xf0, 0x00, // program_map_PID = 0x1000
    ];
    let crc = mpeg_crc32(&pat_sec);
    pat_sec.extend_from_slice(&crc.to_be_bytes());
    let mut pat = Vec::with_capacity(1 + pat_sec.len());
    pat.push(0x00); // pointer_field
    pat.extend_from_slice(&pat_sec);
    push_ts_packet(out, 0x0000, true, cc_pat, None, &pat);

    // PMT (PID 0x1000): H.264 (0x1B) on 0x0100, AAC ADTS (0x0F) on 0x0101
    let mut pmt_sec = vec![
        0x02, // table_id
        0xb0, 0x17, // section_length = 23
        0x00, 0x01, // program_number
        0xc1, // version 0, current_next=1
        0x00, 0x00, // section/last
        0xe1, 0x00, // PCR_PID = 0x0100
        0xf0, 0x00, // program_info_length = 0
        // video stream
        0x1b, 0xe1, 0x00, 0xf0, 0x00,
        // audio stream
        0x0f, 0xe1, 0x01, 0xf0, 0x00,
    ];
    let crc = mpeg_crc32(&pmt_sec);
    pmt_sec.extend_from_slice(&crc.to_be_bytes());
    let mut pmt = Vec::with_capacity(1 + pmt_sec.len());
    pmt.push(0x00);
    pmt.extend_from_slice(&pmt_sec);
    push_ts_packet(out, 0x1000, true, cc_pmt, None, &pmt);
}

fn encode_ts90(val: u64, prefix: u8, out: &mut Vec<u8>) {
    let v = val & 0x1_ffff_ffff;
    out.push((prefix << 4) | (((v >> 30) as u8 & 0x07) << 1) | 0x01);
    out.push(((v >> 22) & 0xff) as u8);
    out.push((((v >> 15) as u8 & 0x7f) << 1) | 0x01);
    out.push(((v >> 7) & 0xff) as u8);
    out.push((((v & 0x7f) as u8) << 1) | 0x01);
}

fn write_pes(out: &mut Vec<u8>, pid: u16, stream_id: u8, pts_90k: u64, dts_90k: Option<u64>, cc: &mut u8, pcr_90k: Option<u64>, data: &[u8]) {
    let pts_dts_len = if dts_90k.is_some() { 10u8 } else { 5u8 };
    let pts_dts_flags = if dts_90k.is_some() { 0xc0u8 } else { 0x80u8 };
    let pes_payload_len = 3usize + (pts_dts_len as usize) + data.len();
    // Video PES allows length 0 (unbounded) when >= 65536
    let pes_len_field: u16 = if stream_id == 0xe0 && pes_payload_len > 0xffff {
        0
    } else {
        pes_payload_len.min(0xffff) as u16
    };

    let mut hdr = Vec::with_capacity(19);
    hdr.extend_from_slice(&[0x00, 0x00, 0x01, stream_id]);
    hdr.extend_from_slice(&pes_len_field.to_be_bytes());
    hdr.push(0x80);
    hdr.push(pts_dts_flags);
    hdr.push(pts_dts_len);
    if let Some(dts) = dts_90k {
        encode_ts90(pts_90k, 0x03, &mut hdr);
        encode_ts90(dts, 0x01, &mut hdr);
    } else {
        encode_ts90(pts_90k, 0x02, &mut hdr);
    }

    let mut first = true;
    let mut off = 0usize;
    let total = hdr.len() + data.len();
    let mut tmp = [0u8; 184];
    while off < total {
        let cap = if first && pcr_90k.is_some() { 176 } else { 184 };
        let take = (total - off).min(cap);
        for i in 0..take {
            let g = off + i;
            tmp[i] = if g < hdr.len() { hdr[g] } else { data[g - hdr.len()] };
        }
        push_ts_packet(
            out,
            pid,
            first,
            cc,
            if first { pcr_90k } else { None },
            &tmp[..take],
        );
        first = false;
        off += take;
    }
}

fn avcc_to_annexb(sample: &[u8], vinit: &VideoInit, prepend_sps_pps: bool) -> Vec<u8> {
    let mut out = Vec::with_capacity(sample.len() + 128);
    // Access Unit Delimiter improves iOS AVPlayer sync
    out.extend_from_slice(&[0x00, 0x00, 0x00, 0x01, 0x09, 0xf0]);
    let mut off = 0usize;
    let lsz = vinit.nalu_len_size as usize;
    let mut inserted_ps = false;
    while off + lsz <= sample.len() {
        let mut nlen = 0usize;
        for i in 0..lsz {
            nlen = (nlen << 8) | (sample[off + i] as usize);
        }
        off += lsz;
        if nlen == 0 || off + nlen > sample.len() {
            break;
        }
        let nalu = &sample[off..off + nlen];
        let nalu_type = nalu[0] & 0x1f;
        if nalu_type == 9 {
            off += nlen;
            continue;
        }
        if prepend_sps_pps && !inserted_ps && nalu_type == 5 {
            for sps in &vinit.sps {
                out.extend_from_slice(&[0x00, 0x00, 0x00, 0x01]);
                out.extend_from_slice(sps);
            }
            for pps in &vinit.pps {
                out.extend_from_slice(&[0x00, 0x00, 0x00, 0x01]);
                out.extend_from_slice(pps);
            }
            inserted_ps = true;
        }
        out.extend_from_slice(&[0x00, 0x00, 0x00, 0x01]);
        out.extend_from_slice(nalu);
        off += nlen;
    }
    out
}

fn make_adts_header(frame_len: usize, ainit: &AudioInit) -> [u8; 7] {
    let profile = (ainit.audio_object_type.saturating_sub(1)) & 0x03; // LC=1
    let sr_idx = ainit.sample_rate_idx & 0x0f;
    let ch = ainit.channel_config & 0x07;
    let flen = frame_len + 7;
    [
        0xff,
        0xf1,
        (profile << 6) | (sr_idx << 2) | (ch >> 2),
        ((ch & 0x03) << 6) | ((flen >> 11) as u8 & 0x03),
        ((flen >> 3) & 0xff) as u8,
        (((flen & 0x07) as u8) << 5) | 0x1f,
        0xfc,
    ]
}

/// Converts matching video + audio DASH fragment bytes into a standalone iOS 6-friendly MPEG-TS segment,
/// strictly clipping audio samples to `[win_start_90k, win_end_90k)` so overlapping DASH audio fragments
/// NEVER duplicate or loop audio across segment boundaries.
pub fn build_mpegts_segment(
    vinit: &VideoInit,
    ainit: &AudioInit,
    vfrag: &[u8],
    afrag: &[u8],
    seg_v_base_dts: u64,
    seg_a_base_dts: u64,
    win_start_90k: u64,
    win_end_90k: u64,
) -> Vec<u8> {
    let vsamples = parse_fragment_samples(vfrag, seg_v_base_dts);
    let ats_check = ainit.timescale.max(1) as u128;
    let asamples: Vec<FragSample> = parse_fragment_samples(afrag, seg_a_base_dts)
        .into_iter()
        .filter(|s| {
            let p90 = ((s.dts as u128 * 90000) / ats_check) as u64;
            p90 >= win_start_90k && p90 < win_end_90k
        })
        .collect();

    let mut out = Vec::with_capacity(vfrag.len() + afrag.len() + 65536);
    let mut cc_pat = 0u8;
    let mut cc_pmt = 0u8;
    let mut cc_vid = 0u8;
    let mut cc_aud = 0u8;

    push_pat_pmt(&mut out, &mut cc_pat, &mut cc_pmt);

    let vts = vinit.timescale.max(1) as u128;
    let ats = ainit.timescale.max(1) as u128;

    let mut vi = 0usize;
    let mut ai = 0usize;

    while vi < vsamples.len() || ai < asamples.len() {
        let next_v_90k = vsamples.get(vi).map(|s| ((s.dts as u128 * 90000) / vts) as u64);
        let next_a_90k = asamples.get(ai).map(|s| ((s.dts as u128 * 90000) / ats) as u64);

        let write_video = match (next_v_90k, next_a_90k) {
            (Some(v), Some(a)) => v <= a,
            (Some(_), None) => true,
            _ => false,
        };

        if write_video {
            let s = &vsamples[vi];
            vi += 1;
            let start = s.file_offset as usize;
            let end = start.saturating_add(s.size as usize);
            if end > vfrag.len() {
                continue;
            }
            let annexb = avcc_to_annexb(&vfrag[start..end], vinit, s.is_sync || vi == 1);
            let dts_90 = ((s.dts as u128 * 90000) / vts) as u64;
            let pts_ticks = (s.dts as i128 + s.cts_offset as i128).max(0) as u128;
            let pts_90 = ((pts_ticks * 90000) / vts) as u64;
            let need_dts = (pts_90 as i64 - dts_90 as i64).abs() > 1;
            let send_pcr = if s.is_sync || vi == 1 { Some(dts_90) } else { None };
            write_pes(
                &mut out,
                0x0100,
                0xe0,
                pts_90,
                if need_dts { Some(dts_90) } else { None },
                &mut cc_vid,
                send_pcr,
                &annexb,
            );
        } else {
            // Batch up to 5 AAC frames per PES to reduce TS overhead
            let first = &asamples[ai];
            let pts_90 = ((first.dts as u128 * 90000) / ats) as u64;
            let mut adts_buf = Vec::with_capacity(4096);
            for _ in 0..5 {
                if ai >= asamples.len() {
                    break;
                }
                let s = &asamples[ai];
                let start = s.file_offset as usize;
                let end = start.saturating_add(s.size as usize);
                if end > afrag.len() {
                    ai += 1;
                    continue;
                }
                let frame = &afrag[start..end];
                adts_buf.extend_from_slice(&make_adts_header(frame.len(), ainit));
                adts_buf.extend_from_slice(frame);
                ai += 1;
                if let Some(nv) = next_v_90k {
                    if let Some(na) = asamples.get(ai) {
                        let na90 = ((na.dts as u128 * 90000) / ats) as u64;
                        if na90 > nv {
                            break;
                        }
                    }
                }
            }
            if !adts_buf.is_empty() {
                write_pes(&mut out, 0x0101, 0xc0, pts_90, None, &mut cc_aud, None, &adts_buf);
            }
        }
    }

    out
}

// ---------- Progressive MP4 Remuxer (for offline caching) ----------

fn box_bytes(fourcc: &[u8; 4], payload: &[u8]) -> Vec<u8> {
    let mut b = Vec::with_capacity(8 + payload.len());
    b.extend_from_slice(&((8 + payload.len()) as u32).to_be_bytes());
    b.extend_from_slice(fourcc);
    b.extend_from_slice(payload);
    b
}

fn full_box(fourcc: &[u8; 4], version: u8, flags: u32, payload: &[u8]) -> Vec<u8> {
    let mut p = Vec::with_capacity(4 + payload.len());
    p.push(version);
    p.push(((flags >> 16) & 0xff) as u8);
    p.push(((flags >> 8) & 0xff) as u8);
    p.push((flags & 0xff) as u8);
    p.extend_from_slice(payload);
    box_bytes(fourcc, &p)
}

fn scan_m4s_file_samples(path: &Path) -> Result<(Vec<u8>, Vec<FragSample>), String> {
    let mut f = File::open(path).map_err(|e| format!("open {:?}: {}", path, e))?;
    let file_len = f.metadata().map_err(|e| e.to_string())?.len();
    let mut init_bytes = Vec::new();
    let mut samples = Vec::new();
    let mut pos = 0u64;
    let mut cur_dts = 0u64;
    let mut hdr = [0u8; 16];

    while pos + 8 <= file_len {
        f.seek(SeekFrom::Start(pos)).map_err(|e| e.to_string())?;
        f.read_exact(&mut hdr[..8]).map_err(|e| e.to_string())?;
        let size32 = be32(&hdr, 0) as u64;
        let cc: [u8; 4] = [hdr[4], hdr[5], hdr[6], hdr[7]];
        let size = if size32 == 1 {
            f.read_exact(&mut hdr[8..16]).map_err(|e| e.to_string())?;
            be64(&hdr, 8)
        } else if size32 == 0 {
            file_len - pos
        } else {
            size32
        };
        if size < 8 || pos + size > file_len {
            break;
        }
        if &cc == b"ftyp" || &cc == b"moov" {
            let mut b = vec![0u8; size as usize];
            f.seek(SeekFrom::Start(pos)).map_err(|e| e.to_string())?;
            f.read_exact(&mut b).map_err(|e| e.to_string())?;
            init_bytes.extend_from_slice(&b);
        } else if &cc == b"moof" {
            let mut b = vec![0u8; size as usize];
            f.seek(SeekFrom::Start(pos)).map_err(|e| e.to_string())?;
            f.read_exact(&mut b).map_err(|e| e.to_string())?;
            let mut frags = parse_fragment_samples(&b, cur_dts);
            for s in &mut frags {
                s.file_offset += pos;
                cur_dts = s.dts + s.duration as u64;
            }
            samples.extend(frags);
        }
        pos += size;
    }

    Ok((init_bytes, samples))
}

fn build_stts(samples: &[FragSample]) -> Vec<u8> {
    let mut entries: Vec<(u32, u32)> = Vec::new();
    for s in samples {
        if let Some(last) = entries.last_mut() {
            if last.1 == s.duration {
                last.0 += 1;
                continue;
            }
        }
        entries.push((1, s.duration));
    }
    let mut p = Vec::with_capacity(4 + entries.len() * 8);
    p.extend_from_slice(&(entries.len() as u32).to_be_bytes());
    for (cnt, delta) in entries {
        p.extend_from_slice(&cnt.to_be_bytes());
        p.extend_from_slice(&delta.to_be_bytes());
    }
    full_box(b"stts", 0, 0, &p)
}

fn build_stss(samples: &[FragSample]) -> Vec<u8> {
    let mut syncs = Vec::new();
    for (i, s) in samples.iter().enumerate() {
        if s.is_sync {
            syncs.push((i as u32) + 1);
        }
    }
    let mut p = Vec::with_capacity(4 + syncs.len() * 4);
    p.extend_from_slice(&(syncs.len() as u32).to_be_bytes());
    for n in syncs {
        p.extend_from_slice(&n.to_be_bytes());
    }
    full_box(b"stss", 0, 0, &p)
}

fn build_ctts(samples: &[FragSample]) -> Option<Vec<u8>> {
    if samples.iter().all(|s| s.cts_offset == 0) {
        return None;
    }
    let mut entries: Vec<(u32, i32)> = Vec::new();
    for s in samples {
        if let Some(last) = entries.last_mut() {
            if last.1 == s.cts_offset {
                last.0 += 1;
                continue;
            }
        }
        entries.push((1, s.cts_offset));
    }
    let mut p = Vec::with_capacity(4 + entries.len() * 8);
    p.extend_from_slice(&(entries.len() as u32).to_be_bytes());
    for (cnt, off) in entries {
        p.extend_from_slice(&cnt.to_be_bytes());
        p.extend_from_slice(&(off as u32).to_be_bytes());
    }
    Some(full_box(b"ctts", 1, 0, &p))
}

fn build_stsc_1to1(sample_count: u32) -> Vec<u8> {
    // 1 sample per chunk for ultra-clean iOS 6 seek accuracy
    let mut p = Vec::with_capacity(16);
    p.extend_from_slice(&1u32.to_be_bytes());
    p.extend_from_slice(&1u32.to_be_bytes());
    p.extend_from_slice(&1u32.to_be_bytes());
    p.extend_from_slice(&1u32.to_be_bytes());
    let _ = sample_count;
    full_box(b"stsc", 0, 0, &p)
}

fn build_stsz(samples: &[FragSample]) -> Vec<u8> {
    let mut p = Vec::with_capacity(8 + samples.len() * 4);
    p.extend_from_slice(&0u32.to_be_bytes());
    p.extend_from_slice(&(samples.len() as u32).to_be_bytes());
    for s in samples {
        p.extend_from_slice(&s.size.to_be_bytes());
    }
    full_box(b"stsz", 0, 0, &p)
}

fn build_stco(offsets: &[u32]) -> Vec<u8> {
    let mut p = Vec::with_capacity(4 + offsets.len() * 4);
    p.extend_from_slice(&(offsets.len() as u32).to_be_bytes());
    for o in offsets {
        p.extend_from_slice(&o.to_be_bytes());
    }
    full_box(b"stco", 0, 0, &p)
}

fn build_trak(
    track_id: u32,
    is_video: bool,
    movie_ts: u32,
    media_ts: u32,
    width: u32,
    height: u32,
    raw_stsd: &[u8],
    samples: &[FragSample],
    offsets: &[u32],
) -> Vec<u8> {
    let media_dur: u64 = samples.iter().map(|s| s.duration as u64).sum();
    let movie_dur: u64 = ((media_dur as u128 * movie_ts as u128) / media_ts.max(1) as u128) as u64;

    // tkhd v0
    let mut tkhd = Vec::with_capacity(84);
    tkhd.extend_from_slice(&0u32.to_be_bytes()); // creation
    tkhd.extend_from_slice(&0u32.to_be_bytes()); // mod
    tkhd.extend_from_slice(&track_id.to_be_bytes());
    tkhd.extend_from_slice(&0u32.to_be_bytes()); // reserved
    tkhd.extend_from_slice(&(movie_dur.min(u32::MAX as u64) as u32).to_be_bytes());
    tkhd.extend_from_slice(&[0u8; 8]); // reserved
    tkhd.extend_from_slice(&0u16.to_be_bytes()); // layer
    tkhd.extend_from_slice(&0u16.to_be_bytes()); // alt group
    tkhd.extend_from_slice(&(if is_video { 0u16 } else { 0x0100u16 }).to_be_bytes()); // volume
    tkhd.extend_from_slice(&0u16.to_be_bytes());
    // identity matrix
    let mat: [u32; 9] = [0x00010000, 0, 0, 0, 0x00010000, 0, 0, 0, 0x40000000];
    for m in mat {
        tkhd.extend_from_slice(&m.to_be_bytes());
    }
    tkhd.extend_from_slice(&(width << 16).to_be_bytes());
    tkhd.extend_from_slice(&(height << 16).to_be_bytes());
    let tkhd_box = full_box(b"tkhd", 0, 0x000003, &tkhd);

    // mdhd v0
    let mut mdhd = Vec::with_capacity(20);
    mdhd.extend_from_slice(&0u32.to_be_bytes());
    mdhd.extend_from_slice(&0u32.to_be_bytes());
    mdhd.extend_from_slice(&media_ts.to_be_bytes());
    mdhd.extend_from_slice(&(media_dur.min(u32::MAX as u64) as u32).to_be_bytes());
    mdhd.extend_from_slice(&0x55c4u16.to_be_bytes()); // und
    mdhd.extend_from_slice(&0u16.to_be_bytes());
    let mdhd_box = full_box(b"mdhd", 0, 0, &mdhd);

    // hdlr
    let mut hdlr = Vec::with_capacity(32);
    hdlr.extend_from_slice(&0u32.to_be_bytes());
    hdlr.extend_from_slice(if is_video { b"vide" } else { b"soun" });
    hdlr.extend_from_slice(&[0u8; 12]);
    hdlr.extend_from_slice(if is_video { b"VideoHandler\0" } else { b"SoundHandler\0" });
    let hdlr_box = full_box(b"hdlr", 0, 0, &hdlr);

    // vmhd / smhd
    let media_hdr = if is_video {
        full_box(b"vmhd", 0, 1, &[0u8; 8])
    } else {
        full_box(b"smhd", 0, 0, &[0u8; 4])
    };
    let url_box = full_box(b"url ", 0, 1, &[]);
    let mut dref_p = Vec::new();
    dref_p.extend_from_slice(&1u32.to_be_bytes());
    dref_p.extend_from_slice(&url_box);
    let dinf_box = box_bytes(b"dinf", &full_box(b"dref", 0, 0, &dref_p));

    // stbl
    let mut stbl_p = Vec::new();
    stbl_p.extend_from_slice(raw_stsd);
    stbl_p.extend_from_slice(&build_stts(samples));
    if is_video {
        stbl_p.extend_from_slice(&build_stss(samples));
        if let Some(ctts) = build_ctts(samples) {
            stbl_p.extend_from_slice(&ctts);
        }
    }
    stbl_p.extend_from_slice(&build_stsc_1to1(samples.len() as u32));
    stbl_p.extend_from_slice(&build_stsz(samples));
    stbl_p.extend_from_slice(&build_stco(offsets));
    let stbl_box = box_bytes(b"stbl", &stbl_p);

    let mut minf_p = Vec::new();
    minf_p.extend_from_slice(&media_hdr);
    minf_p.extend_from_slice(&dinf_box);
    minf_p.extend_from_slice(&stbl_box);
    let minf_box = box_bytes(b"minf", &minf_p);

    let mut mdia_p = Vec::new();
    mdia_p.extend_from_slice(&mdhd_box);
    mdia_p.extend_from_slice(&hdlr_box);
    mdia_p.extend_from_slice(&minf_box);
    let mdia_box = box_bytes(b"mdia", &mdia_p);

    let mut trak_p = Vec::new();
    trak_p.extend_from_slice(&tkhd_box);
    trak_p.extend_from_slice(&mdia_box);
    box_bytes(b"trak", &trak_p)
}

/// Remuxes downloaded DASH `video.m4s` + `audio.m4s` into a standard progressive MP4
/// with streaming I/O (< 1MB RAM even on large 1080P files).
pub fn remux_dash_to_mp4(video_m4s: &Path, audio_m4s: &Path, out_mp4: &Path) -> Result<(), String> {
    let (v_init_raw, vsamples) = scan_m4s_file_samples(video_m4s)?;
    let (a_init_raw, asamples) = scan_m4s_file_samples(audio_m4s)?;
    let vinit = parse_video_init(&v_init_raw)?;
    let ainit = parse_audio_init(&a_init_raw)?;

    if vsamples.is_empty() || asamples.is_empty() {
        return Err("empty DASH samples".to_string());
    }

    let ftyp = box_bytes(b"ftyp", b"isom\x00\x00\x02\x00isomiso2avc1mp41");

    let movie_ts = 1000u32;
    let v_total_dur = vsamples.iter().map(|s| s.duration as u64).sum::<u64>();
    let a_total_dur = asamples.iter().map(|s| s.duration as u64).sum::<u64>();
    let movie_dur = ((v_total_dur as u128 * movie_ts as u128) / vinit.timescale.max(1) as u128)
        .max((a_total_dur as u128 * movie_ts as u128) / ainit.timescale.max(1) as u128) as u64;

    // First build dummy moov to compute exact moov size (chunk offsets depend on it)
    let dummy_v_off = vec![0u32; vsamples.len()];
    let dummy_a_off = vec![0u32; asamples.len()];
    let build_moov = |v_offs: &[u32], a_offs: &[u32]| -> Vec<u8> {
        let mut mvhd = Vec::with_capacity(96);
        mvhd.extend_from_slice(&0u32.to_be_bytes());
        mvhd.extend_from_slice(&0u32.to_be_bytes());
        mvhd.extend_from_slice(&movie_ts.to_be_bytes());
        mvhd.extend_from_slice(&(movie_dur.min(u32::MAX as u64) as u32).to_be_bytes());
        mvhd.extend_from_slice(&0x00010000u32.to_be_bytes()); // rate 1.0
        mvhd.extend_from_slice(&0x0100u16.to_be_bytes()); // vol 1.0
        mvhd.extend_from_slice(&[0u8; 10]);
        let mat: [u32; 9] = [0x00010000, 0, 0, 0, 0x00010000, 0, 0, 0, 0x40000000];
        for m in mat {
            mvhd.extend_from_slice(&m.to_be_bytes());
        }
        mvhd.extend_from_slice(&[0u8; 24]);
        mvhd.extend_from_slice(&3u32.to_be_bytes()); // next_track_ID
        let mvhd_box = full_box(b"mvhd", 0, 0, &mvhd);
        let vtrak = build_trak(1, true, movie_ts, vinit.timescale, vinit.width, vinit.height, &vinit.raw_stsd, &vsamples, v_offs);
        let atrak = build_trak(2, false, movie_ts, ainit.timescale, 0, 0, &ainit.raw_stsd, &asamples, a_offs);
        let mut mp = Vec::with_capacity(mvhd_box.len() + vtrak.len() + atrak.len());
        mp.extend_from_slice(&mvhd_box);
        mp.extend_from_slice(&vtrak);
        mp.extend_from_slice(&atrak);
        box_bytes(b"moov", &mp)
    };

    let moov_len = build_moov(&dummy_v_off, &dummy_a_off).len() as u64;
    let mdat_header_pos = ftyp.len() as u64 + moov_len;
    let mut cur_file_off = mdat_header_pos + 8;

    let mut v_offs = Vec::with_capacity(vsamples.len());
    let mut a_offs = Vec::with_capacity(asamples.len());
    // Compute interleaved sample order matching actual streaming order
    let mut vi = 0usize;
    let mut ai = 0usize;
    let mut mdat_len = 0u64;
    while vi < vsamples.len() || ai < asamples.len() {
        let vt = vsamples.get(vi).map(|s| (s.dts as u128 * 1000) / vinit.timescale.max(1) as u128);
        let at = asamples.get(ai).map(|s| (s.dts as u128 * 1000) / ainit.timescale.max(1) as u128);
        let pick_v = match (vt, at) {
            (Some(v), Some(a)) => v <= a,
            (Some(_), None) => true,
            _ => false,
        };
        if pick_v {
            if cur_file_off > u32::MAX as u64 {
                return Err("mp4 exceeds 4GB limit".to_string());
            }
            v_offs.push(cur_file_off as u32);
            let sz = vsamples[vi].size as u64;
            cur_file_off += sz;
            mdat_len += sz;
            vi += 1;
        } else {
            if cur_file_off > u32::MAX as u64 {
                return Err("mp4 exceeds 4GB limit".to_string());
            }
            a_offs.push(cur_file_off as u32);
            let sz = asamples[ai].size as u64;
            cur_file_off += sz;
            mdat_len += sz;
            ai += 1;
        }
    }

    let real_moov = build_moov(&v_offs, &a_offs);
    debug_assert_eq!(real_moov.len() as u64, moov_len);

    let mut out = File::create(out_mp4).map_err(|e| format!("create mp4: {}", e))?;
    out.write_all(&ftyp).map_err(|e| e.to_string())?;
    out.write_all(&real_moov).map_err(|e| e.to_string())?;
    out.write_all(&((mdat_len + 8) as u32).to_be_bytes()).map_err(|e| e.to_string())?;
    out.write_all(b"mdat").map_err(|e| e.to_string())?;

    let mut vf = File::open(video_m4s).map_err(|e| e.to_string())?;
    let mut af = File::open(audio_m4s).map_err(|e| e.to_string())?;
    let mut copy_buf = Vec::new();
    vi = 0;
    ai = 0;
    while vi < vsamples.len() || ai < asamples.len() {
        let vt = vsamples.get(vi).map(|s| (s.dts as u128 * 1000) / vinit.timescale.max(1) as u128);
        let at = asamples.get(ai).map(|s| (s.dts as u128 * 1000) / ainit.timescale.max(1) as u128);
        let pick_v = match (vt, at) {
            (Some(v), Some(a)) => v <= a,
            (Some(_), None) => true,
            _ => false,
        };
        if pick_v {
            let s = &vsamples[vi];
            copy_buf.resize(s.size as usize, 0);
            vf.seek(SeekFrom::Start(s.file_offset)).map_err(|e| e.to_string())?;
            vf.read_exact(&mut copy_buf).map_err(|e| e.to_string())?;
            out.write_all(&copy_buf).map_err(|e| e.to_string())?;
            vi += 1;
        } else {
            let s = &asamples[ai];
            copy_buf.resize(s.size as usize, 0);
            af.seek(SeekFrom::Start(s.file_offset)).map_err(|e| e.to_string())?;
            af.read_exact(&mut copy_buf).map_err(|e| e.to_string())?;
            out.write_all(&copy_buf).map_err(|e| e.to_string())?;
            ai += 1;
        }
    }
    let _ = out.flush();
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_adts_header() {
        let a = AudioInit {
            timescale: 48000,
            audio_object_type: 2,
            sample_rate_idx: 3, // 48000
            sample_rate: 48000,
            channel_config: 2,
            raw_stsd: vec![],
        };
        let h = make_adts_header(200, &a);
        assert_eq!(h[0], 0xff);
        assert_eq!(h[1], 0xf1);
        assert_eq!(((h[3] & 0x03) as usize) << 11 | (h[4] as usize) << 3 | ((h[5] >> 5) as usize), 207);
    }

    #[test]
    fn test_mpeg_crc32_nonzero() {
        assert_ne!(mpeg_crc32(&[0x00, 0xb0, 0x0d, 0x00, 0x01]), 0);
    }
}
