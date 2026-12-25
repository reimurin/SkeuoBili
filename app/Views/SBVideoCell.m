#import "SBVideoCell.h"
#import "../Theme/SBTheme.h"
#import "../Services/SBImageLoader.h"
#import "../Services/SBSettings.h"
#import <QuartzCore/QuartzCore.h>

@interface SBVideoCell ()
@property (nonatomic, strong) UIView *cardBg;
@end

@implementation SBVideoCell

+ (CGFloat)preferredHeight {
    CGFloat base = [SBTheme isPad] ? 116.0f : 98.0f;
    float s = [SBSettings shared].uiFontScale;
    if (s > 1.15f) base += floorf((s - 1.15f) * 44.0f);
    return base;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier {
    self = [super initWithStyle:style reuseIdentifier:reuseIdentifier];
    if (self) {
        self.backgroundColor = [UIColor clearColor];
        self.contentView.backgroundColor = [UIColor clearColor];
        self.selectionStyle = UITableViewCellSelectionStyleNone;

        _cardBg = [[UIView alloc] init];
        [SBTheme styleCard:_cardBg];
        [self.contentView addSubview:_cardBg];

        _coverView = [[UIImageView alloc] init];
        _coverView.contentMode = UIViewContentModeScaleAspectFill;
        _coverView.clipsToBounds = YES;
        _coverView.layer.cornerRadius = 5.0f;
        _coverView.layer.borderWidth = 1.0f;
        _coverView.layer.borderColor = [UIColor colorWithWhite:0.0f alpha:0.20f].CGColor;
        [_cardBg addSubview:_coverView];

        _durationLabel = [[UILabel alloc] init];
        _durationLabel.backgroundColor = [UIColor colorWithWhite:0.0f alpha:0.72f];
        _durationLabel.textColor = [UIColor whiteColor];
        _durationLabel.font = [SBTheme boldFont:10.0f];
        _durationLabel.textAlignment = NSTextAlignmentCenter;
        _durationLabel.layer.cornerRadius = 3.0f;
        _durationLabel.layer.masksToBounds = YES;
        [_cardBg addSubview:_durationLabel];

        _titleLabel = [[UILabel alloc] init];
        _titleLabel.backgroundColor = [SBTheme cardColor];
        _titleLabel.opaque = YES;
        _titleLabel.textColor = [SBTheme primaryTextColor];
        _titleLabel.font = [SBTheme boldFont:[SBTheme isPad] ? 16.0f : 14.5f];
        _titleLabel.numberOfLines = 2;
        _titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;
        [_cardBg addSubview:_titleLabel];

        _ownerLabel = [[UILabel alloc] init];
        _ownerLabel.backgroundColor = [SBTheme cardColor];
        _ownerLabel.opaque = YES;
        _ownerLabel.textColor = [SBTheme secondaryTextColor];
        _ownerLabel.font = [SBTheme bodyFont:[SBTheme isPad] ? 13.0f : 12.0f];
        [_cardBg addSubview:_ownerLabel];

        _statLabel = [[UILabel alloc] init];
        _statLabel.backgroundColor = [SBTheme cardColor];
        _statLabel.opaque = YES;
        _statLabel.textColor = [SBTheme secondaryTextColor];
        _statLabel.font = [SBTheme bodyFont:[SBTheme isPad] ? 12.5f : 11.5f];
        [_cardBg addSubview:_statLabel];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.contentView.bounds.size.width;
    CGFloat h = self.contentView.bounds.size.height;
    CGFloat padX = [SBTheme isPad] ? 16.0f : 8.0f;
    self.cardBg.frame = CGRectMake(padX, 4.0f, MAX(100.0f, w - padX * 2.0f), MAX(40.0f, h - 8.0f));

    CGFloat ch = self.cardBg.bounds.size.height - 14.0f;
    CGFloat cw = floorf(ch * 1.6f);
    self.coverView.frame = CGRectMake(7.0f, 7.0f, cw, ch);
    self.durationLabel.frame = CGRectMake(CGRectGetMaxX(self.coverView.frame) - 42.0f,
                                          CGRectGetMaxY(self.coverView.frame) - 17.0f,
                                          39.0f, 15.0f);

    CGFloat tx = CGRectGetMaxX(self.coverView.frame) + 12.0f;
    CGFloat tw = MAX(80.0f, self.cardBg.bounds.size.width - tx - 10.0f);
    CGFloat titleH = floorf(self.cardBg.bounds.size.height * 0.50f);
    self.titleLabel.frame = CGRectMake(tx, 6.0f, tw, titleH);
    self.ownerLabel.frame = CGRectMake(tx, CGRectGetMaxY(self.coverView.frame) - 42.0f, tw, 20.0f);
    self.statLabel.frame = CGRectMake(tx, CGRectGetMaxY(self.coverView.frame) - 20.0f, tw, 20.0f);
}

- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    [super setHighlighted:highlighted animated:animated];
    UIColor *bg = highlighted
        ? [UIColor colorWithRed:0.93f green:0.93f blue:0.95f alpha:1.0f]
        : [SBTheme cardColor];
    self.cardBg.backgroundColor = bg;
    self.titleLabel.backgroundColor = bg;
    self.ownerLabel.backgroundColor = bg;
    self.statLabel.backgroundColor = bg;
}

- (void)configureWithDict:(NSDictionary *)item {
    // Re-apply scaled fonts so live font-size changes reflect immediately
    self.titleLabel.font = [SBTheme boldFont:[SBTheme isPad] ? 16.0f : 14.5f];
    self.ownerLabel.font = [SBTheme bodyFont:[SBTheme isPad] ? 13.0f : 12.0f];
    self.statLabel.font = [SBTheme bodyFont:[SBTheme isPad] ? 12.5f : 11.5f];
    self.titleLabel.text = item[@"title"] ?: @"";
    NSString *owner = item[@"owner"] ?: @"";
    self.ownerLabel.text = owner.length ? [NSString stringWithFormat:@"UP：%@", owner] : @"";

    long long view = [item[@"view"] longLongValue];
    long long dm = [item[@"danmaku"] longLongValue];
    NSInteger dur = [item[@"duration"] integerValue];
    self.durationLabel.text = [SBTheme formatDuration:dur];
    self.durationLabel.hidden = (dur <= 0);

    if (item[@"progress_sec"]) {
        NSInteger prog = [item[@"progress_sec"] integerValue];
        NSString *part = item[@"part_title"];
        if (part.length && [item[@"part"] integerValue] > 1) {
            self.statLabel.text = [NSString stringWithFormat:@"看到 %@ · P%ld %@", [SBTheme formatDuration:prog], (long)[item[@"part"] integerValue], part];
        } else {
            self.statLabel.text = [NSString stringWithFormat:@"看到 %@ / %@", [SBTheme formatDuration:prog], [SBTheme formatDuration:dur]];
        }
    } else {
        self.statLabel.text = [NSString stringWithFormat:@"播放 %@  ·  弹幕 %@", [SBTheme formatCount:view], [SBTheme formatCount:dm]];
    }

    NSString *cover = item[@"cover"] ?: @"";
    CGFloat ch = [SBVideoCell preferredHeight] - 22.0f;
    [[SBImageLoader shared] loadImageURL:cover intoImageView:self.coverView targetSize:CGSizeMake(floorf(ch * 1.6f), ch)];
}

@end
