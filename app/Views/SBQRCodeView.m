#import "SBQRCodeView.h"

@implementation SBQRCodeView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.backgroundColor = [UIColor whiteColor];
    }
    return self;
}

- (void)setMatrixRows:(NSArray *)matrixRows {
    _matrixRows = matrixRows;
    [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(ctx, [UIColor whiteColor].CGColor);
    CGContextFillRect(ctx, self.bounds);

    NSInteger n = (NSInteger)self.matrixRows.count;
    if (n <= 0) return;

    CGFloat pad = 12.0f;
    CGFloat avail = MIN(self.bounds.size.width, self.bounds.size.height) - pad * 2.0f;
    CGFloat cell = floorf(avail / n);
    if (cell < 1.0f) cell = 1.0f;
    CGFloat total = cell * n;
    CGFloat ox = floorf((self.bounds.size.width - total) * 0.5f);
    CGFloat oy = floorf((self.bounds.size.height - total) * 0.5f);

    CGContextSetFillColorWithColor(ctx, [UIColor blackColor].CGColor);
    for (NSInteger y = 0; y < n; y++) {
        NSString *row = self.matrixRows[y];
        NSInteger len = (NSInteger)row.length;
        for (NSInteger x = 0; x < len; x++) {
            if ([row characterAtIndex:x] == '1') {
                CGContextFillRect(ctx, CGRectMake(ox + x * cell, oy + y * cell, cell, cell));
            }
        }
    }
}

@end
