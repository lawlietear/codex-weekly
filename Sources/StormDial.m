#import "StormDial.h"

static const CGFloat Side = 164;
static NSColor *Paper(void) { return [NSColor colorWithRed:0.97 green:0.93 blue:0.83 alpha:1]; }
static NSColor *Copper(void) { return [NSColor colorWithRed:0.92 green:0.66 blue:0.43 alpha:1]; }

// Fractions start at twelve o'clock and increase clockwise in AppKit coordinates.
static NSPoint PointOnDial(NSPoint center, CGFloat radius, double fraction) {
    double angle = 2 * M_PI * fraction;
    return NSMakePoint(center.x + radius * sin(angle), center.y + radius * cos(angle));
}

static void QuotaScale(NSPoint center, double fraction, BOOL stale) {
    const NSInteger divisions = 50;
    NSColor *active = [Paper() colorWithAlphaComponent:stale ? 0.57 : 0.98];
    for (NSInteger i = 0; i < divisions; i++) {
        BOOL major = i % 5 == 0;
        CGFloat outer = 54;
        CGFloat inner = outer - (major ? 8 : 5.5);
        NSPoint start = PointOnDial(center, inner, (double)i/divisions);
        NSPoint end = PointOnDial(center, outer, (double)i/divisions);
        NSBezierPath *mark = [NSBezierPath bezierPath];
        mark.lineWidth = major ? 2.6 : 2;
        [mark moveToPoint:start];
        [mark lineToPoint:end];
        [[Paper() colorWithAlphaComponent:0.22] setStroke];
        [mark stroke];
        double fill = MIN(1, MAX(0, fraction*divisions-i));
        if (fill > 0) {
            [mark removeAllPoints];
            [mark moveToPoint:start];
            [mark lineToPoint:PointOnDial(center, inner + fill*(outer-inner), (double)i/divisions)];
            [active setStroke];
            [mark stroke];
        }
    }
}

static void DrawResetScale(NSPoint center, double fraction) {
    const CGFloat radius = 42;
    NSBezierPath *track = [NSBezierPath bezierPathWithOvalInRect:
        NSMakeRect(center.x-radius, center.y-radius, radius*2, radius*2)];
    track.lineWidth = 0.8;
    [[Copper() colorWithAlphaComponent:0.32] setStroke];
    [track stroke];
    if (fraction <= 0) return;
    fraction = MIN(1, fraction);
    NSBezierPath *arc = [NSBezierPath bezierPath];
    [arc appendBezierPathWithArcWithCenter:center radius:radius startAngle:90
                                  endAngle:90-360*fraction clockwise:YES];
    arc.lineWidth = 1.5;
    [Copper() setStroke];
    [arc stroke];
    NSPoint tip = PointOnDial(center, radius, fraction);
    NSBezierPath *index = [NSBezierPath bezierPath];
    [index moveToPoint:NSMakePoint(tip.x,tip.y+2.7)];
    [index lineToPoint:NSMakePoint(tip.x+2.7,tip.y)];
    [index lineToPoint:NSMakePoint(tip.x,tip.y-2.7)];
    [index lineToPoint:NSMakePoint(tip.x-2.7,tip.y)];
    [index closePath];
    [Copper() setFill];
    [index fill];
}

static void DrawReading(NSString *value, CGFloat baseline) {
    BOOL hasPercent = [value hasSuffix:@"%"];
    NSString *digits = hasPercent ? [value substringToIndex:value.length-1] : value;
    CGFloat size = digits.length > 2 ? 32 : 37;
    NSFont *font = [NSFont fontWithName:@"AvenirNextCondensed-DemiBold" size:size]
        ?: [NSFont monospacedDigitSystemFontOfSize:size weight:NSFontWeightSemibold];
    NSFont *unit = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    NSDictionary *style = @{NSFontAttributeName:font, NSForegroundColorAttributeName:Paper()};
    NSDictionary *unitStyle = @{NSFontAttributeName:unit, NSForegroundColorAttributeName:Paper()};
    CGFloat width = [digits sizeWithAttributes:style].width;
    CGFloat unitWidth = hasPercent ? 2 + [@"%" sizeWithAttributes:unitStyle].width : 0;
    CGFloat x = (Side-width-unitWidth)/2;
    [digits drawAtPoint:NSMakePoint(x, baseline+font.descender) withAttributes:style];
    if (hasPercent) {
        CGFloat y = baseline + font.capHeight - unit.capHeight + unit.descender;
        [@"%" drawAtPoint:NSMakePoint(x+width+2,y) withAttributes:unitStyle];
    }
}

static void CenterText(NSString *value, CGFloat y, NSFont *font, NSColor *color) {
    NSDictionary *style = @{NSFontAttributeName:font, NSForegroundColorAttributeName:color};
    CGFloat width = [value sizeWithAttributes:style].width;
    [value drawAtPoint:NSMakePoint((Side-width)/2, y) withAttributes:style];
}

static void DrawMasthead(void) {
    NSFont *roman = [NSFont fontWithName:@"Didot" size:12] ?: [NSFont userFontOfSize:12];
    NSFont *italic = [NSFont fontWithName:@"Didot-Italic" size:12] ?: roman;
    NSMutableAttributedString *title = [[NSMutableAttributedString alloc] initWithString:@"CODEX Weekly"
        attributes:@{NSFontAttributeName:roman, NSForegroundColorAttributeName:Paper(), NSKernAttributeName:@0.9}];
    [title addAttributes:@{NSFontAttributeName:italic, NSKernAttributeName:@0.1}
                   range:[title.string rangeOfString:@"Weekly"]];
    [title drawAtPoint:NSMakePoint((Side-title.size.width)/2,142)];
}

@implementation StormDial
- (void)rightMouseDown:(NSEvent *)event { [NSMenu popUpContextMenu:self.menuProvider() withEvent:event forView:self]; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)mouseDown:(NSEvent *)event { if (event.modifierFlags & NSEventModifierFlagControl) [self rightMouseDown:event]; else [self.window performWindowDragWithEvent:event]; }
- (NSString *)quotaValue {
    if (!self.weekly) return @"—";
    return [NSString stringWithFormat:@"%.0f%%", 100-[self.weekly[@"usedPercent"] doubleValue]];
}
- (NSTimeInterval)resetTime {
    id reset = self.weekly[@"resetsAt"];
    return [reset isKindOfClass:NSNumber.class] ? [reset doubleValue] : 0;
}
- (NSString *)countdown:(NSDate *)now {
    if (!self.weekly) return self.errorText ? @"等待读取周额度" : @"正在读取…";
    if (self.resetTime <= 0) return @"重置时间未知";
    double seconds = self.resetTime - now.timeIntervalSince1970;
    if (seconds <= 0) return @"重置待确认";
    NSInteger m = ceil(seconds/60);
    if (m >= 1440) return [NSString stringWithFormat:@"距重置  %ld 天 %ld 小时", m/1440, m%1440/60];
    if (m >= 60) return [NSString stringWithFormat:@"距重置  %ld 小时 %ld 分", m/60, m%60];
    return [NSString stringWithFormat:@"距重置  %ld 分钟", m];
}
- (BOOL)isStale {
    return self.weekly && (self.errorText || -self.observed.timeIntervalSinceNow > 600 ||
        (self.resetTime > 0 && self.resetTime <= NSDate.date.timeIntervalSince1970));
}
- (void)updateDisplay {
    NSString *desc = [NSString stringWithFormat:@"外环 %@ %@，内环 %@",
                      self.isStale ? @"上次周额度剩余" : @"周额度剩余", self.quotaValue,
                      [self countdown:NSDate.date]];
    self.toolTip = self.errorText ? [desc stringByAppendingFormat:@"\n%@", self.errorText] : desc;
    [self setAccessibilityElement:YES];
    [self setAccessibilityRole:NSAccessibilityImageRole];
    [self setAccessibilityLabel:self.toolTip];
    self.needsDisplay = YES;
}
- (void)drawRect:(NSRect)dirty {
    NSDate *now = NSDate.date;
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:25 yRadius:25] addClip];
    [[NSColor colorWithWhite:0.065 alpha:1] setFill];
    NSRectFill(self.bounds);
    // Square crop keeps the tower and its reflection in proportion.
    NSSize image = self.art.size;
    CGFloat crop = MIN(image.width,image.height);
    [self.art drawInRect:self.bounds fromRect:NSMakeRect(image.width-crop,0,crop,crop)
               operation:NSCompositingOperationSourceOver fraction:0.83];
    NSPoint center = NSMakePoint(Side/2,82);
    [[NSColor colorWithWhite:0.055 alpha:0.80] setFill];
    [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(center.x-57,center.y-57,114,114)] fill];
    double quota = self.weekly ? 1-[self.weekly[@"usedPercent"] doubleValue]/100 : 0;
    double time = self.resetTime > 0 ? (self.resetTime-now.timeIntervalSince1970)/(7*86400.0) : 0;
    QuotaScale(center,quota,self.isStale);
    DrawResetScale(center,time);
    NSFont *caption = [NSFont fontWithName:@"STSongti-SC-Regular" size:9.5]
        ?: [NSFont fontWithName:@"Songti SC" size:9.5] ?: [NSFont systemFontOfSize:9.5];
    DrawMasthead();
    DrawReading(self.quotaValue,79);
    CenterText(self.isStale ? @"上次余量" : @"本周余量",61,caption,[Paper() colorWithAlphaComponent:0.92]);
    CenterText([self countdown:now],12,caption,Copper());
}
@end
