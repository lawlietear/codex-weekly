#import <Cocoa/Cocoa.h>
#import <UserNotifications/UserNotifications.h>
#import <QuartzCore/QuartzCore.h>
#import "Usage.h"
#import "StormDial.h"
#import "Analysis.h"

static NSColor *Ink(void) { return [NSColor colorWithRed:0.12 green:0.15 blue:0.13 alpha:1]; }
static NSColor *Ivory(void) { return [NSColor colorWithRed:0.91 green:0.89 blue:0.82 alpha:1]; }
static NSColor *Rust(void) { return [NSColor colorWithRed:0.62 green:0.23 blue:0.17 alpha:1]; }
static NSColor *ThemeText(NSString *theme) { return [theme isEqual:@"archive"] ? Ink() : Ivory(); }
static NSColor *ThemeMuted(NSString *theme) { return [theme isEqual:@"archive"] ? [NSColor colorWithRed:0.40 green:0.41 blue:0.36 alpha:1] : [Ivory() colorWithAlphaComponent:0.76]; }
static NSColor *ThemeWarning(NSString *theme) { return [theme isEqual:@"archive"] ? Rust() : [NSColor colorWithRed:0.98 green:0.70 blue:0.49 alpha:1]; }
static NSArray<NSString *> *ThemeKeys(void) { return @[@"storm",@"archive",@"letter"]; }
static NSArray<NSString *> *ThemeNames(void) { return @[@"暴雨监测仪",@"基金会档案",@"箱中来信"]; }
static NSFont *DisplayFont(CGFloat size) { return [NSFont fontWithName:@"Bodoni 72" size:size] ?: [NSFont fontWithName:@"Didot" size:size] ?: [NSFont fontWithName:@"Baskerville" size:size] ?: [NSFont systemFontOfSize:size]; }
static NSFont *ChineseFont(CGFloat size) { return [NSFont fontWithName:@"STSongti-SC-Regular" size:size] ?: [NSFont fontWithName:@"Songti SC" size:size] ?: [NSFont systemFontOfSize:size]; }
static void Spark(NSPoint center,CGFloat radius,NSColor *color) {
    NSBezierPath *path=[NSBezierPath bezierPath];
    for(NSInteger i=0;i<8;i++) { double angle=M_PI_2+i*M_PI/4,r=i%2 ? radius*0.17 : radius; NSPoint p=NSMakePoint(center.x+cos(angle)*r,center.y+sin(angle)*r); if(i) [path lineToPoint:p]; else [path moveToPoint:p]; }
    [path closePath]; [color setFill]; [path fill];
}
static NSString *Number(id n) { if (![n isKindOfClass:NSNumber.class]) return @"—"; NSNumberFormatter *f = [NSNumberFormatter new]; f.numberStyle = NSNumberFormatterDecimalStyle; return [f stringFromNumber:n]; }
static NSString *LongLabel(NSDictionary *usage) { return [usage[@"long"][@"windowDurationMins"] integerValue] == 10080 ? @"当前剩余（周额度）" : @"当前剩余（长周期）"; }
static BOOL ResetDue(NSDictionary *window) {
    id reset = window[@"resetsAt"];
    return [reset isKindOfClass:NSNumber.class] && [reset doubleValue] > 0 && [reset doubleValue] <= NSDate.date.timeIntervalSince1970;
}
static NSImage *StatusBadgeImage(NSString *theme,NSString *value,BOOL warning,BOOL stale) {
    BOOL archive=[theme isEqual:@"archive"],letter=[theme isEqual:@"letter"];
    CGFloat width=[value isEqual:@"100%"] ? 70 : 64;
    NSImage *image=[NSImage imageWithSize:NSMakeSize(width,22) flipped:NO drawingHandler:^BOOL(NSRect bounds) {
        NSColor *paper=archive ? [NSColor colorWithRed:0.89 green:0.87 blue:0.79 alpha:1] : letter ? [NSColor colorWithRed:0.10 green:0.25 blue:0.26 alpha:1] : [NSColor colorWithRed:0.13 green:0.15 blue:0.14 alpha:1];
        NSColor *ink=warning ? ThemeWarning(theme) : archive ? [NSColor colorWithRed:0.36 green:0.39 blue:0.27 alpha:1] : letter ? [NSColor colorWithRed:0.88 green:0.91 blue:0.79 alpha:1] : [NSColor colorWithRed:0.91 green:0.85 blue:0.69 alpha:1];
        NSRect r=NSInsetRect(bounds,1,2); NSBezierPath *shape;
        if(archive) {
            shape=[NSBezierPath bezierPath]; [shape moveToPoint:NSMakePoint(1,2)]; [shape lineToPoint:NSMakePoint(1,16)]; [shape lineToPoint:NSMakePoint(5,20)]; [shape lineToPoint:NSMakePoint(width-1,20)]; [shape lineToPoint:NSMakePoint(width-1,6)]; [shape lineToPoint:NSMakePoint(width-5,2)]; [shape closePath];
        } else shape=[NSBezierPath bezierPathWithRoundedRect:r xRadius:letter ? 8 : 4 yRadius:letter ? 8 : 4];
        [paper setFill]; [shape fill]; [[ink colorWithAlphaComponent:0.55] setStroke]; shape.lineWidth=0.6; [shape stroke];
        NSBezierPath *seal=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(6,6,10,10)]; seal.lineWidth=0.6; [seal stroke];
        if(letter) Spark(NSMakePoint(11,11),4,ink);
        else {
            NSBezierPath *mark=[NSBezierPath bezierPath]; mark.lineWidth=0.8;
            if(archive) { [mark moveToPoint:NSMakePoint(8,8)]; [mark lineToPoint:NSMakePoint(8,14)]; [mark lineToPoint:NSMakePoint(14,14)]; [mark moveToPoint:NSMakePoint(10,11)]; [mark lineToPoint:NSMakePoint(14,11)]; }
            else { [mark moveToPoint:NSMakePoint(8,8)]; [mark lineToPoint:NSMakePoint(14,14)]; [mark moveToPoint:NSMakePoint(11,16)]; [mark lineToPoint:NSMakePoint(11,18)]; }
            [mark stroke];
        }
        NSMutableAttributedString *text=[[NSMutableAttributedString alloc] initWithString:value attributes:@{NSFontAttributeName:DisplayFont(16),NSForegroundColorAttributeName:ink}];
        NSRange percent=[value rangeOfString:@"%"];
        if(percent.location!=NSNotFound) [text addAttribute:NSFontAttributeName value:DisplayFont(11) range:percent];
        [text drawAtPoint:NSMakePoint(22,round((22-text.size.height)/2))];
        if(stale) { [ink setFill]; [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(width-6,5,2.5,2.5)] fill]; }
        return YES;
    }];
    image.template=NO; return image;
}

@interface ArchiveCardView : NSView
@property(nonatomic, copy) NSMenu *(^menuProvider)(void);
@property(nonatomic) NSImage *art;
@property(nonatomic) NSString *theme;
@property(nonatomic) NSPoint dragStart, dragOrigin;
@end
@implementation ArchiveCardView
- (NSView *)hitTest:(NSPoint)point { return [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:18 yRadius:18] containsPoint:[self convertPoint:point fromView:self.superview]] ? self : nil; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }
- (void)mouseDown:(NSEvent *)event {
    if (event.modifierFlags & NSEventModifierFlagControl) [self rightMouseDown:event];
    else { self.dragStart=[self.window convertPointToScreen:event.locationInWindow]; self.dragOrigin=self.window.frame.origin; }
}
- (void)mouseDragged:(NSEvent *)event {
    NSPoint pointer=[self.window convertPointToScreen:event.locationInWindow];
    [self.window setFrameOrigin:NSMakePoint(self.dragOrigin.x+pointer.x-self.dragStart.x,self.dragOrigin.y+pointer.y-self.dragStart.y)];
}
- (void)rightMouseDown:(NSEvent *)event { [NSMenu popUpContextMenu:self.menuProvider() withEvent:event forView:self]; }
- (void)drawRect:(NSRect)dirtyRect {
    [NSGraphicsContext saveGraphicsState];
    [[NSBezierPath bezierPathWithRoundedRect:self.bounds xRadius:18 yRadius:18] addClip];
    NSColor *base=[self.theme isEqual:@"archive"] ? [NSColor colorWithRed:0.89 green:0.87 blue:0.79 alpha:1] : [self.theme isEqual:@"letter"] ? [NSColor colorWithRed:0.10 green:0.25 blue:0.26 alpha:1] : [NSColor colorWithWhite:0.055 alpha:1];
    [base setFill]; NSRectFill(self.bounds);
    [self.art drawInRect:NSMakeRect(0,NSHeight(self.bounds)-280,400,280) fromRect:NSZeroRect operation:NSCompositingOperationSourceOver fraction:1 respectFlipped:YES hints:nil];
    CGFloat h=NSHeight(self.bounds);
    NSBezierPath *rule=[NSBezierPath bezierPath]; rule.lineWidth=0.45;
    [[Ivory() colorWithAlphaComponent:0.44] setStroke];
    if([self.theme isEqual:@"letter"]) {
        [rule moveToPoint:NSMakePoint(211,h-26)]; [rule lineToPoint:NSMakePoint(256,h-26)];
        [rule moveToPoint:NSMakePoint(18,h-249)]; [rule lineToPoint:NSMakePoint(191,h-249)]; [rule stroke];
        Spark(NSMakePoint(30,h-25),7,Ivory()); Spark(NSMakePoint(17,h-249),2.5,Ivory());
        NSBezierPath *orbit=[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(22,h-33,16,16)]; orbit.lineWidth=0.4; [orbit stroke];
    } else if([self.theme isEqual:@"archive"]) {
        [[Ink() colorWithAlphaComponent:0.45] setStroke]; [rule moveToPoint:NSMakePoint(25,h-240)]; [rule lineToPoint:NSMakePoint(207,h-240)]; [rule stroke]; Spark(NSMakePoint(25,h-240),3,Ink());
        [[NSColor colorWithRed:0.69 green:0.33 blue:0.28 alpha:0.65] setStroke]; NSBezierPath *underline=[NSBezierPath bezierPath]; [underline moveToPoint:NSMakePoint(280,h-168)]; [underline lineToPoint:NSMakePoint(386,h-166)]; underline.lineWidth=1.3; [underline stroke];
    } else { [rule moveToPoint:NSMakePoint(155,h-30)]; [rule lineToPoint:NSMakePoint(238,h-30)]; [rule stroke]; }
    [NSGraphicsContext restoreGraphicsState];
}

@end
@interface QuotaView : NSView
@property(nonatomic) double percent;
@property(nonatomic) BOOL refreshing;
@property(nonatomic) NSInteger highlight;
@property(nonatomic) NSString *theme;
@end
@implementation QuotaView
- (void)drawRect:(NSRect)dirtyRect {
    BOOL letter=[self.theme isEqual:@"letter"],archive=[self.theme isEqual:@"archive"];
    CGFloat inset=letter ? 9 : 0,gap=archive ? 3 : 4;
    double width = (self.bounds.size.width-2*inset-6*gap)/7;
    NSColor *ink=archive ? [NSColor colorWithRed:0.43 green:0.45 blue:0.33 alpha:1] : letter ? [NSColor colorWithRed:0.88 green:0.91 blue:0.79 alpha:1] : [NSColor colorWithRed:0.86 green:0.84 blue:0.77 alpha:1];
    if(letter) { [[ink colorWithAlphaComponent:0.55] setStroke]; NSBezierPath *line=[NSBezierPath bezierPath]; [line moveToPoint:NSMakePoint(0,NSMidY(self.bounds))]; [line lineToPoint:NSMakePoint(NSWidth(self.bounds),NSMidY(self.bounds))]; line.lineWidth=0.5; [line stroke]; Spark(NSMakePoint(2.5,NSMidY(self.bounds)),3,ink); Spark(NSMakePoint(NSWidth(self.bounds)-2.5,NSMidY(self.bounds)),3,ink); }
    for (NSInteger i = 0; i < 7; i++) {
        NSRect r = NSMakeRect(inset+i*(width+gap),2,width,self.bounds.size.height-4);
        NSBezierPath *shape;
        if(archive) { shape=[NSBezierPath bezierPath]; [shape moveToPoint:NSMakePoint(NSMinX(r),NSMinY(r))]; [shape lineToPoint:NSMakePoint(NSMinX(r),NSMaxY(r)-3)]; [shape lineToPoint:NSMakePoint(NSMinX(r)+3,NSMaxY(r))]; [shape lineToPoint:NSMakePoint(NSMaxX(r),NSMaxY(r))]; [shape lineToPoint:NSMakePoint(NSMaxX(r),NSMinY(r)+3)]; [shape lineToPoint:NSMakePoint(NSMaxX(r)-3,NSMinY(r))]; [shape closePath]; }
        else shape=[NSBezierPath bezierPathWithRoundedRect:r xRadius:letter ? NSHeight(r)/2 : 0.7 yRadius:letter ? NSHeight(r)/2 : 0.7];
        [[ink colorWithAlphaComponent:archive ? 0.22 : 0.14] setFill]; [shape fill];
        double fraction = MAX(0,MIN(1,self.percent/100*7-i));
        if (fraction > 0) {
            [NSGraphicsContext saveGraphicsState]; [shape addClip]; NSRect fill = r; fill.size.width *= fraction;
            [(self.percent<=20 ? ThemeWarning(self.theme) : ink) setFill]; NSRectFill(fill);
            if(!letter) { NSRectClip(fill); [[Ink() colorWithAlphaComponent:0.10] setFill]; for(NSInteger n=0;n<22;n++) NSRectFill(NSMakeRect(NSMinX(r)+(n*13%MAX(1,(NSInteger)width)),NSMinY(r)+(n*7%MAX(1,(NSInteger)NSHeight(r))),0.5,0.5)); }
            [NSGraphicsContext restoreGraphicsState];
        }
        [[ThemeText(self.theme) colorWithAlphaComponent:self.refreshing && i == self.highlight ? 0.85 : 0.3] setStroke]; shape.lineWidth = 0.5; [shape stroke];
    }
}
@end
@interface DetailWindow : NSWindow
@end
@implementation DetailWindow
- (BOOL)canBecomeKeyWindow { return YES; }
- (void)cancelOperation:(id)sender { if (self.styleMask & NSWindowStyleMaskTitled) [self orderOut:nil]; }
- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == 96) [NSApp sendAction:@selector(refresh) to:NSApp.delegate from:self];
    else [super keyDown:event];
}
@end

@interface AppDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, UNUserNotificationCenterDelegate>
@property(nonatomic) DetailWindow *window;
@property(nonatomic) ArchiveCardView *standardCard;
@property(nonatomic) StormDial *dial;
@property(nonatomic) BOOL miniMode;
@property(nonatomic) NSWindow *historyWindow;
@property(nonatomic) NSTableView *table;
@property(nonatomic) NSArray *rows;
@property(nonatomic) NSTextField *titleLabel, *percentLabel, *usedLabel, *resetLabel, *shortLabel, *shortResetLabel, *daysLabel, *statusLabel, *errorLabel, *historySummary, *headerLabel, *hintLabel, *benefitCaptionLabel, *resetDateLabel;
@property(nonatomic) QuotaView *bar;
@property(nonatomic) NSStatusItem *statusItem;
@property(nonatomic) NSString *theme;
@property(nonatomic) NSTimer *refreshTimer, *countdownTimer, *animationTimer;
@property(nonatomic) CodexUsageReader *reader;
@property(nonatomic) UsageHistory *history;
@property(nonatomic, strong) dispatch_queue_t historyQueue;
@property(nonatomic) NSDictionary *usage;
@property(nonatomic) NSDate *lastRefresh;
@property(nonatomic) NSString *readError, *historyError, *settingsError;
@property(nonatomic) BOOL refreshing, stopping;
@property(nonatomic) double animationFrom, animationTo;
@property(nonatomic) NSTimeInterval animationStart;
@property(nonatomic) NSMutableSet *notified;
@end

@implementation AppDelegate
- (instancetype)init {
    if ((self = [super init])) {
        _historyQueue = dispatch_queue_create("local.codexweekly.history", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}
- (NSString *)dataDirectory {
    NSString *override = NSProcessInfo.processInfo.environment[@"CW_DATA_DIR"];
    return override.length ? override : [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/CodexWeekly"];
}
- (NSString *)loginPath { return [NSHomeDirectory() stringByAppendingPathComponent:@"Library/LaunchAgents/local.codexweekly.app.plist"]; }
- (BOOL)loginEnabled { return [NSFileManager.defaultManager fileExistsAtPath:self.loginPath]; }
- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    NSMenu *mainMenu = [NSMenu new], *appMenu = [NSMenu new]; NSMenuItem *appItem = [NSMenuItem new]; appItem.submenu = appMenu;
    [mainMenu addItem:appItem]; NSMenuItem *refresh=[appMenu addItemWithTitle:@"刷新" action:@selector(refresh) keyEquivalent:@"r"]; refresh.target=self; [appMenu addItemWithTitle:@"退出 CodexWeekly" action:@selector(terminate:) keyEquivalent:@"q"]; NSApp.mainMenu = mainMenu;
    [NSUserDefaults.standardUserDefaults registerDefaults:@{@"windowOpacity":@1.0,@"alwaysOnTop":@NO,@"lowQuotaAlerts":@NO,@"cardTheme":@"storm"}];
    self.history = [[UsageHistory alloc] initWithPath:[self.dataDirectory stringByAppendingPathComponent:@"history.json"]]; self.notified = [NSMutableSet set];
    [self buildWindow];
    [self setCardMini:[NSUserDefaults.standardUserDefaults boolForKey:@"miniCard"]];
    [self buildStatusItem];
    [NSApp addObserver:self forKeyPath:@"currentSystemPresentationOptions" options:0 context:NULL];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(didWake:) name:NSWorkspaceDidWakeNotification object:nil];
    self.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:300 target:self selector:@selector(refresh) userInfo:nil repeats:YES];
    self.countdownTimer = [NSTimer scheduledTimerWithTimeInterval:60 target:self selector:@selector(updateUI) userInfo:nil repeats:YES];
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--enable-login-item"] && !self.loginEnabled) [self setLoginEnabled:YES];
    [self updateUI];
    NSRect visible = self.window.screen.visibleFrame;
    if (!NSContainsRect(visible,self.window.frame)) { NSRect frame=self.window.frame; frame.origin.x=MAX(NSMinX(visible),MIN(NSMaxX(visible)-NSWidth(frame),NSMinX(frame))); frame.origin.y=MAX(NSMinY(visible),MIN(NSMaxY(visible)-NSHeight(frame),NSMinY(frame))); [self.window setFrame:frame display:NO]; }
    [self refresh];
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--background"]) [self.window orderFront:nil]; else [self showWindow];
    [self updateFullscreenVisibility];
}
- (void)didWake:(NSNotification *)notification { [self refresh]; }
- (void)applicationWillTerminate:(NSNotification *)notification {
    [NSApp removeObserver:self forKeyPath:@"currentSystemPresentationOptions"];
    self.stopping = YES; [self.refreshTimer invalidate]; [self.countdownTimer invalidate]; [self.animationTimer invalidate]; [self.reader cancel]; [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    // Finish already queued atomic writes, without waiting for the CLI.
    dispatch_sync(self.historyQueue, ^{});
    if(self.statusItem) [NSStatusBar.systemStatusBar removeStatusItem:self.statusItem];
}
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible { [self showWindow]; return YES; }
- (NSTextField *)label:(NSString *)text frame:(NSRect)frame size:(CGFloat)size color:(NSColor *)color {
    NSTextField *label = [NSTextField labelWithString:text]; label.frame = frame; label.font = [NSFont systemFontOfSize:size]; label.textColor = color; label.lineBreakMode = NSLineBreakByTruncatingTail; label.maximumNumberOfLines=1; [self.window.contentView addSubview:label]; return label;
}
- (void)buildWindow {
    self.theme=[NSUserDefaults.standardUserDefaults stringForKey:@"cardTheme"] ?: @"storm";
    self.window = [[DetailWindow alloc] initWithContentRect:NSMakeRect(0,0,400,280) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"CodexWeekly · 桌面卡片"; self.window.delegate = self; self.window.releasedWhenClosed = NO;
    self.window.appearance = [NSAppearance appearanceNamed:NSAppearanceNameAqua]; self.window.backgroundColor = NSColor.clearColor; self.window.opaque = NO; self.window.hasShadow = YES;
    self.window.collectionBehavior = NSWindowCollectionBehaviorManaged | NSWindowCollectionBehaviorFullScreenNone;
    ArchiveCardView *card = [[ArchiveCardView alloc] initWithFrame:NSMakeRect(0,0,360,252)]; self.standardCard=card; self.window.contentView=card; card.wantsLayer=YES; card.layer.cornerRadius=18; card.layer.masksToBounds=YES;
    __weak AppDelegate *weakSelf=self; card.menuProvider=^NSMenu *{ return [weakSelf cardMenu]; };
    self.headerLabel = [self label:@"CODEX WEEKLY" frame:NSZeroRect size:12 color:Ivory()];
    self.titleLabel = [self label:@"当前剩余（周额度）" frame:NSZeroRect size:12 color:Ink()];
    self.percentLabel = [self label:@"—" frame:NSZeroRect size:90 color:Ink()];
    self.benefitCaptionLabel=[self label:@"如果现在重置" frame:NSZeroRect size:10 color:Ivory()];
    self.usedLabel = [self label:@"等待读取" frame:NSZeroRect size:20 color:Ivory()];
    self.bar = [[QuotaView alloc] initWithFrame:NSZeroRect]; [card addSubview:self.bar];
    self.daysLabel = [self label:@"" frame:NSZeroRect size:10 color:Ink()]; self.daysLabel.hidden=YES;
    self.resetDateLabel=[self label:@"下次重置时间待更新" frame:NSZeroRect size:11 color:Ink()];
    self.resetLabel = [self label:@"" frame:NSZeroRect size:13 color:Ink()];
    self.shortLabel = [self label:@"" frame:NSZeroRect size:11 color:Ink()];
    self.shortResetLabel = [self label:@"" frame:NSZeroRect size:10 color:Ink()];
    self.statusLabel = [self label:@"正在读取…" frame:NSZeroRect size:9 color:Ink()];
    self.hintLabel = [self label:@"拖动 · 右键菜单" frame:NSZeroRect size:9 color:Ink()]; self.hintLabel.alignment=NSTextAlignmentRight;
    self.errorLabel = [self label:@"" frame:NSZeroRect size:10 color:Rust()]; self.errorLabel.maximumNumberOfLines=2;
    self.shortLabel.hidden=YES; self.shortResetLabel.hidden=YES; self.errorLabel.hidden=YES;
    [self applyAppearance]; [self applyTheme]; [self.window center];
}
- (void)setCardMini:(BOOL)mini {
    self.miniMode = mini;
    [NSUserDefaults.standardUserDefaults setBool:mini forKey:@"miniCard"];
    if (!self.window) return;
    [self.window setFrameAutosaveName:@""];
    NSPoint top = NSMakePoint(NSMinX(self.window.frame), NSMaxY(self.window.frame));
    if (mini) {
        if (!self.dial) {
            self.dial = [[StormDial alloc] initWithFrame:NSMakeRect(0,0,164,164)];
            self.dial.art = [[NSImage alloc] initWithContentsOfFile:[NSBundle.mainBundle pathForResource:@"storm" ofType:@"png" inDirectory:@"Themes"]];
            __weak AppDelegate *owner = self;
            self.dial.menuProvider = ^NSMenu *{ return [owner cardMenu]; };
        }
        self.window.contentView = self.dial;
        [self.window setContentSize:NSMakeSize(164,164)];
        self.dial.bounds = NSMakeRect(0,0,164,164);
    } else {
        self.window.contentView = self.standardCard;
        [self layoutDetails];
    }
    self.window.title = mini ? @"CodexWeekly Mini" : @"CodexWeekly · 桌面卡片";
    [self.window setFrameTopLeftPoint:top];
    NSString *name = mini ? @"CodexWeeklyMiniCard" : @"CodexWeeklyCard";
    [self.window setFrameUsingName:name force:NO];
    [self.window setFrameAutosaveName:name];
    [self updateUI];
}
- (void)toggleCardMode { [self setCardMini:!self.miniMode]; }
- (void)application:(NSApplication *)application openURLs:(NSArray<NSURL *> *)urls {
    for (NSURL *url in urls) {
        if ([url.absoluteString isEqualToString:@"codexweekly://mini"]) {
            [self setCardMini:YES];
            if (self.window) [self showWindow];
        }
    }
}
- (void)updateFullscreenVisibility {
    BOOL fullscreen = (NSApp.currentSystemPresentationOptions & NSApplicationPresentationFullScreen) != 0;
    self.statusItem.visible = !fullscreen;
    if (fullscreen) [self.window orderOut:nil];
    else if (!self.window.visible) [self.window orderFront:nil];
}
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (object == NSApp && [keyPath isEqualToString:@"currentSystemPresentationOptions"]) [self updateFullscreenVisibility];
    else [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
}
- (NSColor *)quotaColor:(double)remaining { return remaining<=20 ? ThemeWarning(self.theme) : ThemeText(self.theme); }
- (void)applyTheme {
    ArchiveCardView *card=self.standardCard; card.theme=self.theme; self.bar.theme=self.theme;
    NSString *path=[NSBundle.mainBundle pathForResource:self.theme ofType:@"png" inDirectory:@"Themes"];
    card.art=path ? [[NSImage alloc] initWithContentsOfFile:path] : nil;
    NSColor *text=ThemeText(self.theme),*secondary=ThemeMuted(self.theme);
    for (NSTextField *label in @[self.titleLabel,self.resetLabel,self.resetDateLabel,self.shortLabel]) label.textColor=text;
    for (NSTextField *label in @[self.statusLabel,self.hintLabel,self.shortResetLabel]) label.textColor=secondary;
    self.headerLabel.textColor=Ivory(); self.errorLabel.textColor=ThemeWarning(self.theme);
    self.statusLabel.font=[NSFont systemFontOfSize:10]; self.hintLabel.font=[NSFont systemFontOfSize:10];
    self.headerLabel.attributedStringValue=[[NSAttributedString alloc] initWithString:@"CODEX WEEKLY" attributes:@{NSFontAttributeName:DisplayFont([self.theme isEqual:@"archive"] ? 20 : 11),NSForegroundColorAttributeName:Ivory(),NSKernAttributeName:[self.theme isEqual:@"archive"] ? @0 : @2}];
    self.titleLabel.font=ChineseFont(12); self.resetDateLabel.font=ChineseFont(11); self.resetLabel.font=ChineseFont([self.theme isEqual:@"storm"] ? 16 : 12);
    self.percentLabel.font=DisplayFont([self.theme isEqual:@"archive"] ? 103 : [self.theme isEqual:@"letter"] ? 88 : 99);
    self.benefitCaptionLabel.font=ChineseFont([self.theme isEqual:@"letter"] ? 11 : 12);
    self.benefitCaptionLabel.textColor=[self.theme isEqual:@"letter"] ? Ink() : Ivory();
    [self layoutDetails]; card.needsDisplay=YES;
}
- (void)layoutDetails {
    CGFloat extra=(self.shortLabel.hidden ? 0 : 42)+(self.errorLabel.hidden ? 0 : 34),height=280+extra;
    NSRect frame=self.window.frame; frame.origin.y+=NSHeight(frame)-height*0.9; frame.size=NSMakeSize(360,height*0.9); [self.window setFrame:frame display:YES];
    self.window.contentView.bounds=NSMakeRect(0,0,400,height);
    // All coordinates use the top of the 400×280 artwork; optional rows extend below it.
    void (^place)(NSView *,CGFloat,CGFloat,CGFloat,CGFloat)=^(NSView *view,CGFloat x,CGFloat top,CGFloat width,CGFloat h) { view.frame=NSMakeRect(x,height-top-h,width,h); };
    if ([self.theme isEqual:@"archive"]) {
        place(self.headerLabel,14,6,241,30); place(self.titleLabel,23,55,235,21); place(self.percentLabel,14,47,194,125);
        place(self.benefitCaptionLabel,278,107,117,22); place(self.usedLabel,276,129,119,38);
        place(self.bar,19,174,190,17); place(self.resetDateLabel,18,200,235,22); place(self.resetLabel,18,219,235,19);
        place(self.statusLabel,28,243,126,16); place(self.hintLabel,152,243,100,16);
    } else if ([self.theme isEqual:@"letter"]) {
        place(self.headerLabel,58,18,245,20); place(self.titleLabel,25,49,226,21); place(self.percentLabel,20,48,190,93);
        place(self.benefitCaptionLabel,29,169,76,20); place(self.usedLabel,108,164,96,30);
        place(self.bar,14,142,202,12); place(self.resetDateLabel,25,207,202,20); place(self.resetLabel,25,228,178,22);
        place(self.statusLabel,25,255,86,15); place(self.hintLabel,111,255,104,15);
    } else {
        place(self.headerLabel,26,20,264,20); place(self.titleLabel,42,49,230,21); place(self.percentLabel,51,70,183,100);
        place(self.benefitCaptionLabel,265,118,127,20); place(self.usedLabel,265,138,127,31);
        place(self.bar,29,187,331,14); place(self.resetDateLabel,30,210,234,20); place(self.resetLabel,30,232,235,28);
        place(self.statusLabel,275,235,108,15); place(self.hintLabel,275,252,108,15);
    }
    CGFloat top=286;
    if (!self.shortLabel.hidden) { place(self.shortLabel,22,top,356,18); place(self.shortResetLabel,22,top+18,356,16); top+=42; }
    place(self.errorLabel,22,top,356,28);
    [self fitPercentLabel]; self.window.contentView.needsDisplay=YES;
}
- (void)fitPercentLabel {
    CGFloat preferred=[self.theme isEqual:@"archive"] ? 125 : [self.theme isEqual:@"letter"] ? 88 : 99;
    CGFloat small=[self.theme isEqual:@"archive"] ? 0.5 : 0.65;
    NSMutableAttributedString *value=[[NSMutableAttributedString alloc] initWithString:self.percentLabel.stringValue attributes:@{NSFontAttributeName:DisplayFont(preferred),NSForegroundColorAttributeName:self.percentLabel.textColor}];
    NSRange percent=[value.string rangeOfString:@"%"];
    if(percent.location!=NSNotFound) [value addAttribute:NSFontAttributeName value:DisplayFont(preferred*small) range:percent];
    CGFloat scale=MIN(1,(NSWidth(self.percentLabel.frame)-4)/MAX(1,value.size.width));
    [value enumerateAttribute:NSFontAttributeName inRange:NSMakeRange(0,value.length) options:0 usingBlock:^(NSFont *font,NSRange range,BOOL *stop) { [value addAttribute:NSFontAttributeName value:[NSFont fontWithDescriptor:font.fontDescriptor size:font.pointSize*scale] range:range]; }];
    self.percentLabel.attributedStringValue=value;
}
- (void)changeTheme:(NSMenuItem *)sender {
    if (self.miniMode) [self setCardMini:NO];
    self.theme=sender.representedObject; [NSUserDefaults.standardUserDefaults setObject:self.theme forKey:@"cardTheme"];
    [self applyTheme]; [self updateUI];
}
- (void)buildStatusItem {
    self.statusItem=[NSStatusBar.systemStatusBar statusItemWithLength:NSVariableStatusItemLength];
    self.statusItem.button.imagePosition=NSImageOnly; [self updateStatusItem];
}
- (void)updateStatusItem {
    if(!self.statusItem) return;
    NSDictionary *quota=self.usage[@"long"];
    NSString *value=quota ? [NSString stringWithFormat:@"%.0f%%",100-[quota[@"usedPercent"] doubleValue]] : @"—";
    BOOL stale=self.readError.length>0 || ResetDue(quota);
    self.statusItem.button.image=StatusBadgeImage(self.miniMode ? @"storm" : self.theme,value,stale || (quota && 100-[quota[@"usedPercent"] doubleValue]<=20),stale);
    NSString *label=quota ? [NSString stringWithFormat:@"%@剩余 %@",stale ? @"上次" : @"当前",value] : @"额度尚未读取";
    NSString *detail=quota ? CWResetText(quota[@"resetsAt"],NSDate.date) : @"等待读取额度";
    NSString *state=self.readError.length ? @"读取失败 · 已过期，保留上次数据" : stale ? @"已到重置时间，保留上次数据" : self.refreshing ? @"正在刷新" : self.lastRefresh ? [@"更新于 " stringByAppendingString:[NSDateFormatter localizedStringFromDate:self.lastRefresh dateStyle:NSDateFormatterNoStyle timeStyle:NSDateFormatterShortStyle]] : @"";
    NSString *description=[NSString stringWithFormat:@"CodexWeekly · %@\n%@\n%@",label,detail,state];
    self.statusItem.button.toolTip=description; [self.statusItem.button setAccessibilityLabel:description];
    NSMenu *menu=[self cardMenu]; NSMenuItem *show=[[NSMenuItem alloc] initWithTitle:@"显示桌面卡片" action:@selector(showWindow) keyEquivalent:@""]; show.target=self;
    [menu insertItem:show atIndex:0]; [menu insertItem:NSMenuItem.separatorItem atIndex:1]; self.statusItem.menu=menu;
}
- (void)applyAppearance {
    NSUserDefaults *settings=NSUserDefaults.standardUserDefaults;
    self.window.alphaValue = MAX(0.6,MIN(1,[settings objectForKey:@"windowOpacity"] ? [settings doubleForKey:@"windowOpacity"] : 1));
    self.window.level = [settings boolForKey:@"alwaysOnTop"] ? NSFloatingWindowLevel : NSNormalWindowLevel;
}
- (void)windowDidMove:(NSNotification *)notification { NSWindow *window=notification.object; if (window.frameAutosaveName.length) [window saveFrameUsingName:window.frameAutosaveName]; }
- (void)showWindow {
    BOOL wasVisible = self.window.visible; [self applyAppearance]; [self updateUI]; [NSApp activateIgnoringOtherApps:YES]; [self.window makeKeyAndOrderFront:nil];
    if (!wasVisible && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion) {
        double opacity = self.window.alphaValue; self.window.alphaValue = 0;
        [NSAnimationContext runAnimationGroup:^(NSAnimationContext *context) { context.duration = 0.16; self.window.animator.alphaValue = opacity; } completionHandler:nil];
    }
}
- (BOOL)windowShouldClose:(NSWindow *)sender { if (sender != self.window) [sender orderOut:nil]; return NO; }
- (NSMenu *)cardMenu {
    NSMenu *menu=[NSMenu new]; menu.autoenablesItems=NO;
    NSArray *items=@[@[@"立即刷新",NSStringFromSelector(@selector(refresh))],@[@"用量分析",NSStringFromSelector(@selector(showAnalysis))],@[@"每日历史",NSStringFromSelector(@selector(showHistory))]];
    for (NSArray *row in items) { NSMenuItem *item=[menu addItemWithTitle:row[0] action:NSSelectorFromString(row[1]) keyEquivalent:@""]; item.target=self; if(item.action==@selector(refresh)) item.enabled=!self.refreshing; }
    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *mode = [menu addItemWithTitle:self.miniMode ? @"切换到标准卡片" : @"切换到 Mini 卡片" action:@selector(toggleCardMode) keyEquivalent:@""];
    mode.target = self;
    NSMenuItem *themeItem=[menu addItemWithTitle:self.miniMode ? @"标准卡片主题" : @"主题" action:nil keyEquivalent:@""]; NSMenu *themes=[NSMenu new]; themeItem.submenu=themes;
    for (NSUInteger i=0;i<ThemeKeys().count;i++) { NSMenuItem *item=[themes addItemWithTitle:ThemeNames()[i] action:@selector(changeTheme:) keyEquivalent:@""]; item.target=self; item.representedObject=ThemeKeys()[i]; item.state=[self.theme isEqual:ThemeKeys()[i]]; }
    NSMenuItem *settingsItem=[menu addItemWithTitle:@"设置" action:nil keyEquivalent:@""]; NSMenu *settings=[NSMenu new]; settingsItem.submenu=settings;
    NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults;
    NSArray *options=@[@[@"置顶",NSStringFromSelector(@selector(changeTop:)),@([defaults boolForKey:@"alwaysOnTop"])],@[@"登录时启动",NSStringFromSelector(@selector(changeLogin:)),@(self.loginEnabled)],@[@"低额度提醒",NSStringFromSelector(@selector(changeAlerts:)),@([defaults boolForKey:@"lowQuotaAlerts"])]];
    for (NSArray *row in options) { NSMenuItem *item=[settings addItemWithTitle:row[0] action:NSSelectorFromString(row[1]) keyEquivalent:@""]; item.target=self; item.state=[row[2] boolValue]; }
    NSMenuItem *opacityItem=[settings addItemWithTitle:@"透明度" action:nil keyEquivalent:@""]; NSMenu *opacity=[NSMenu new]; opacityItem.submenu=opacity;
    for (NSInteger value=60;value<=100;value+=10) { NSMenuItem *item=[opacity addItemWithTitle:[NSString stringWithFormat:@"%ld%%",(long)value] action:@selector(changeOpacity:) keyEquivalent:@""]; item.target=self; item.representedObject=@(value/100.0); item.state=fabs(self.window.alphaValue-value/100.0)<0.005; }
    NSMenuItem *path=[settings addItemWithTitle:@"Codex CLI 路径…" action:@selector(configureCLI) keyEquivalent:@""]; path.target=self;
    NSMenuItem *diagnostics=[menu addItemWithTitle:@"复制诊断" action:@selector(copyDiagnostics) keyEquivalent:@""]; diagnostics.target=self;
    [menu addItem:NSMenuItem.separatorItem]; NSMenuItem *quit=[menu addItemWithTitle:@"退出 CodexWeekly" action:@selector(quit) keyEquivalent:@"q"]; quit.target=self;
    return menu;
}
- (void)quit { [NSApp terminate:nil]; }
- (void)saveUsage:(NSDictionary *)usage at:(NSDate *)date {
    NSString *key = usage[@"accountKey"], *path = [self analysisPathForAccount:key];
    UsageHistory *history = self.history;
    dispatch_async(self.historyQueue, ^{
        NSError *error = nil;
        NSUInteger count = [history.data[@"accounts"][key ?: @""][@"resetEvents"] count];
        BOOL due = [history isRecordDueAt:date account:key];
        BOOL saved;
        @autoreleasepool {
            // Release temporary history buffers before building a second large document.
            saved = due ? [history recordUsage:usage at:date error:&error] : [history observeUsage:usage at:date error:&error];
        }
        NSDictionary *profile = history.data[@"accounts"][key ?: @""];
        if (saved && (due || [profile[@"resetEvents"] count] != count) && [NSFileManager.defaultManager fileExistsAtPath:path]) {
            CWWriteAnalysis(profile,NSBundle.mainBundle.resourcePath,path,&error);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.stopping) return;
            self.historyError = error.localizedDescription;
            self.refreshing = NO;
            [self updateUI];
            if (self.historyWindow) [self reloadHistory];
        });
    });
}
- (void)refresh {
    if (self.refreshing || self.stopping) return; self.refreshing = YES; [self updateUI]; [self startAnimation];
    CodexUsageReader *reader = [CodexUsageReader new]; reader.cliPath = CodexUsageReader.discoverCLI; self.reader = reader;
    reader.includeActivity = [self.history isRecordDueAt:NSDate.date account:self.usage[@"accountKey"]] || !self.history.data[@"accounts"][self.usage[@"accountKey"] ?: @""][@"activity"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0), ^{
        NSError *error = nil; NSDictionary *usage = [reader readUsage:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.stopping) return;
            self.reader = nil;
            if (usage) {
                self.usage = usage; self.readError = nil; self.lastRefresh = NSDate.date;
                [self saveUsage:usage at:self.lastRefresh];
                self.animationFrom = self.bar.percent; self.animationTo = 100-[usage[@"long"][@"usedPercent"] doubleValue]; self.animationStart = NSDate.timeIntervalSinceReferenceDate;
                if (NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion || !self.window.visible) self.bar.percent = self.animationTo; else [self startAnimation]; [self maybeNotify];
            } else {
                self.refreshing = NO;
                self.readError = error.localizedDescription ?: @"无法读取用量";
                if (self.historyWindow) [self reloadHistory];
            }
            [self updateUI];
        });
    });
}
- (void)startAnimation {
    if (self.miniMode || self.animationTimer || NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion || !self.window.visible) return;
    self.animationTimer = [NSTimer scheduledTimerWithTimeInterval:0.03 target:self selector:@selector(animate) userInfo:nil repeats:YES];
}
- (void)animate {
    double t = MIN(1,MAX(0,(NSDate.timeIntervalSinceReferenceDate-self.animationStart)/0.24)); self.bar.percent = self.animationFrom+(self.animationTo-self.animationFrom)*(1-pow(1-t,3));
    self.percentLabel.stringValue = self.usage ? [NSString stringWithFormat:@"%.0f%%",self.bar.percent] : @"—"; self.percentLabel.textColor = [self quotaColor:self.bar.percent]; [self fitPercentLabel]; self.bar.highlight = ((NSInteger)(NSDate.timeIntervalSinceReferenceDate*5))%7; self.bar.needsDisplay = YES;
    if ((!self.refreshing && t >= 1) || !self.window.visible) { [self.animationTimer invalidate]; self.animationTimer = nil; }
}
- (void)updateUI {
    if (self.miniMode) {
        self.dial.weekly = nil;
        for (NSString *key in @[@"long", @"short"]) {
            NSDictionary *quota = self.usage[key];
            if ([quota[@"windowDurationMins"] doubleValue] == 10080) { self.dial.weekly = quota; break; }
        }
        self.dial.observed = self.lastRefresh;
        self.dial.errorText = self.readError ?: (self.usage && !self.dial.weekly ? @"未返回七天额度" : nil);
        [self.dial updateDisplay];
        [self updateStatusItem];
        return;
    }
    self.bar.refreshing=self.refreshing; self.bar.needsDisplay=YES;
    NSDictionary *usage=self.usage,*window=usage[@"long"];
    NSString *collection=CWCollectionStatus(self.history.data[@"accounts"][usage[@"accountKey"] ?: @""],NSDate.date);
    if (usage) {
        double remaining=100-[window[@"usedPercent"] doubleValue];
        BOOL stale = self.readError || ResetDue(window);
        self.titleLabel.stringValue=stale ? [LongLabel(usage) stringByReplacingOccurrencesOfString:@"当前" withString:@"上次"] : LongLabel(usage);
        self.percentLabel.textColor=[self quotaColor:remaining];
        if (!self.animationTimer) { self.percentLabel.stringValue=[NSString stringWithFormat:@"%.0f%%",remaining]; self.bar.percent=remaining; }
        NSDictionary *quota=@{@"used":window[@"usedPercent"],@"at":@(self.lastRefresh.timeIntervalSince1970),@"reset":window[@"resetsAt"],@"duration":window[@"windowDurationMins"],@"limitId":usage[@"limitId"],@"source":self.readError ? @"cached" : @"refresh"};
        // The card uses only the reset estimate; it does not display daily history.
        NSDictionary *game=CWQuotaGameStatus(nil,quota,NSDate.date);
        BOOL known=[game[@"netPoints"] isKindOfClass:NSNumber.class]; double net=known ? [game[@"netPoints"] doubleValue] : 0;
        BOOL even=[game[@"modelLevel"] isEqual:@"even"];
        NSString *amount=!known ? @"暂无法估算" : even ? @"基本持平" : [NSString stringWithFormat:@"%@ %.2f%%",net>=0 ? @"多用" : @"少用",fabs(net)];
        NSColor *benefit=[self.theme isEqual:@"letter"] ? Ink() : Ivory();
        if([game[@"modelLevel"] isEqual:@"loss"]) benefit=[self.theme isEqual:@"letter"] ? Rust() : [NSColor colorWithRed:0.99 green:0.72 blue:0.51 alpha:1];
        self.usedLabel.textColor=benefit;
        self.usedLabel.font=known && !even ? DisplayFont([self.theme isEqual:@"letter"] ? 19 : 23) : ChineseFont(13);
        NSMutableAttributedString *metric=[[NSMutableAttributedString alloc] initWithString:amount attributes:@{NSFontAttributeName:self.usedLabel.font,NSForegroundColorAttributeName:benefit}];
        NSRange wordRange=[amount rangeOfString:@" "];
        if (wordRange.location!=NSNotFound) [metric addAttribute:NSFontAttributeName value:ChineseFont([self.theme isEqual:@"letter"] ? 13 : 15) range:NSMakeRange(0,wordRange.location)];
        self.usedLabel.attributedStringValue=metric;
        self.usedLabel.toolTip=@"假设现在补满、下次重置改为7天后；已用量减去本周期经过时间×每天(100÷7)%。正数是多用，负数是少用。";
        NSInteger duration=[window[@"windowDurationMins"] integerValue]; self.daysLabel.stringValue=duration==10080 ? @"周额度 · 每格约 14.3%" : [NSString stringWithFormat:@"额度周期：%g 小时",duration/60.0];
        self.bar.toolTip=self.daysLabel.stringValue;
        NSString *resetText=CWResetText(window[@"resetsAt"],NSDate.date); NSArray *resetParts=[resetText componentsSeparatedByString:@" · "];
        self.resetLabel.stringValue=resetParts.firstObject;
        self.resetDateLabel.stringValue=resetParts.count>1 ? [@"下次重置 " stringByAppendingString:resetParts.lastObject] : @"下次重置";
        self.resetLabel.toolTip=resetText; self.resetDateLabel.toolTip=resetText;
        NSDictionary *shortWindow=usage[@"short"]; self.shortLabel.hidden=!shortWindow; self.shortResetLabel.hidden=!shortWindow;
        self.shortLabel.stringValue=shortWindow ? [NSString stringWithFormat:@"%g 小时额度剩余 %.0f%%",[shortWindow[@"windowDurationMins"] doubleValue]/60,100-[shortWindow[@"usedPercent"] doubleValue]] : @"";
        self.shortResetLabel.stringValue=shortWindow ? CWResetText(shortWindow[@"resetsAt"],NSDate.date) : @"";
        NSDateFormatter *time=[NSDateFormatter new]; time.dateFormat=@"HH:mm";
        self.statusLabel.stringValue=[NSString stringWithFormat:@"%@ %@",self.refreshing ? @"刷新中" : stale ? @"已过期" : @"更新于",[time stringFromDate:self.lastRefresh]];
    } else {
        self.usedLabel.stringValue=@"等待读取"; self.usedLabel.font=ChineseFont(13); self.usedLabel.textColor=[self.theme isEqual:@"letter"] ? Ink() : Ivory(); self.shortLabel.hidden=YES; self.shortResetLabel.hidden=YES;
        self.statusLabel.stringValue=self.refreshing ? @"正在读取…" : @"尚无成功读取的数据";
    }
    self.statusLabel.toolTip=[NSString stringWithFormat:@"5分钟刷新 / 每小时保存\n%@",collection];
    NSString *message=self.readError ?: self.historyError ?: self.settingsError ?: usage[@"tokenError"] ?: usage[@"activityError"];
    self.errorLabel.stringValue=message ? (self.readError ? (usage ? @"额度读取失败 · 已保留上次数据\n右键复制诊断，查看原因" : @"额度读取失败 · 右键复制诊断，查看原因") : @"部分数据未更新 · 右键复制诊断") : @"";
    self.errorLabel.toolTip=message; self.errorLabel.hidden=!message.length; [self layoutDetails];
    [self updateStatusItem];
}
- (void)changeTop:(id)sender { NSUserDefaults *defaults=NSUserDefaults.standardUserDefaults; [defaults setBool:![defaults boolForKey:@"alwaysOnTop"] forKey:@"alwaysOnTop"]; [self applyAppearance]; }
- (void)changeOpacity:(NSMenuItem *)sender { [NSUserDefaults.standardUserDefaults setDouble:[sender.representedObject doubleValue] forKey:@"windowOpacity"]; [self applyAppearance]; }
- (void)setLoginEnabled:(BOOL)enabled {
    NSError *error = nil;
    if (enabled) {
        NSDictionary *plist = @{@"Label":@"local.codexweekly.app",@"ProgramArguments":@[NSBundle.mainBundle.executablePath,@"--background"],@"RunAtLoad":@YES,@"LimitLoadToSessionType":@"Aqua"};
        NSData *data = [NSPropertyListSerialization dataWithPropertyList:plist format:NSPropertyListXMLFormat_v1_0 options:0 error:&error]; if ([NSFileManager.defaultManager createDirectoryAtPath:self.loginPath.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:&error]) [data writeToFile:self.loginPath options:NSDataWritingAtomic error:&error];
    } else if (self.loginEnabled) [NSFileManager.defaultManager removeItemAtPath:self.loginPath error:&error];
    self.settingsError = error ? [@"登录启动设置失败：" stringByAppendingString:error.localizedDescription] : nil; [self applyAppearance]; [self updateUI];
}
- (void)changeLogin:(id)sender { [self setLoginEnabled:!self.loginEnabled]; }
- (void)changeAlerts:(id)sender {
    NSUserDefaults *settings = NSUserDefaults.standardUserDefaults; if ([settings boolForKey:@"lowQuotaAlerts"]) { [settings setBool:NO forKey:@"lowQuotaAlerts"]; [self applyAppearance]; return; }
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter; center.delegate = self;
    [center requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound completionHandler:^(BOOL granted, NSError *error) { dispatch_async(dispatch_get_main_queue(), ^{ [settings setBool:granted forKey:@"lowQuotaAlerts"]; self.settingsError = granted ? nil : @"请在系统设置中允许 CodexWeekly 通知"; [self applyAppearance]; [self updateUI]; if (granted) [self maybeNotify]; }); }];
}
- (void)maybeNotify {
    if (self.readError || ResetDue(self.usage[@"long"]) || ![NSUserDefaults.standardUserDefaults boolForKey:@"lowQuotaAlerts"]) return;
    double remaining = 100-[self.usage[@"long"][@"usedPercent"] doubleValue]; NSInteger threshold = remaining <= 10 ? 10 : remaining <= 20 ? 20 : 0; if (!threshold) return;
    NSString *key = [NSString stringWithFormat:@"%@-%@-%@-%@-%ld",self.usage[@"accountKey"],self.usage[@"limitId"],self.usage[@"long"][@"windowDurationMins"],self.usage[@"long"][@"resetsAt"],(long)threshold]; if ([self.notified containsObject:key]) return; [self.notified addObject:key];
    UNMutableNotificationContent *content = [UNMutableNotificationContent new]; content.title = @"CodexWeekly 额度提醒"; content.body = [NSString stringWithFormat:@"%@仅剩 %.0f%%",LongLabel(self.usage),remaining]; content.sound = UNNotificationSound.defaultSound;
    UNUserNotificationCenter.currentNotificationCenter.delegate = self;
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:[UNNotificationRequest requestWithIdentifier:key content:content trigger:nil] withCompletionHandler:^(NSError *error) { if (error) dispatch_async(dispatch_get_main_queue(), ^{ [self.notified removeObject:key]; self.settingsError = error.localizedDescription; [self updateUI]; }); }];
}
- (void)userNotificationCenter:(UNUserNotificationCenter *)center willPresentNotification:(UNNotification *)notification withCompletionHandler:(void (^)(UNNotificationPresentationOptions))handler { handler(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionSound); }
- (void)configureCLI {
    NSAlert *alert = [NSAlert new]; alert.messageText = @"Codex CLI 路径"; alert.informativeText = @"自动查找本机 CLI，或选择已安装的 codex 可执行文件。"; [alert addButtonWithTitle:@"自动查找"]; [alert addButtonWithTitle:@"选择文件…"]; [alert addButtonWithTitle:@"取消"];
    NSModalResponse choice = [alert runModal]; if (choice == NSAlertThirdButtonReturn) return; NSString *path;
    if (choice == NSAlertFirstButtonReturn) { [NSUserDefaults.standardUserDefaults removeObjectForKey:@"codexPath"]; path = CodexUsageReader.discoverCLI; }
    else { NSOpenPanel *panel = NSOpenPanel.openPanel; panel.canChooseDirectories = NO; panel.title = @"选择 codex 可执行文件"; if ([panel runModal] != NSModalResponseOK) return; path = panel.URL.path; }
    if (![NSFileManager.defaultManager isExecutableFileAtPath:path ?: @""]) { self.settingsError = @"未找到有效的 Codex CLI"; [self updateUI]; return; } [NSUserDefaults.standardUserDefaults setObject:path forKey:@"codexPath"]; self.settingsError = nil; [self refresh];
}
- (void)copyDiagnostics {
    NSString *version=[NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"开发版";
    NSString *text = [NSString stringWithFormat:@"CodexWeekly %@\nCLI: %@\n更新: %@\n%@\n额度错误: %@\n历史错误: %@\nToken: %@\n工作记录: %@\n设置: %@",version,CodexUsageReader.discoverCLI ?: @"未找到",self.lastRefresh ?: @"无",CWCollectionStatus(self.history.data[@"accounts"][self.usage[@"accountKey"] ?: @""],NSDate.date),self.readError ?: @"无",self.historyError ?: @"无",self.usage[@"tokenError"] ?: @"可用",self.usage[@"activityError"] ?: @"无错误",self.settingsError ?: @"无"];
    [NSPasteboard.generalPasteboard clearContents]; [NSPasteboard.generalPasteboard setString:text forType:NSPasteboardTypeString]; self.statusLabel.stringValue = @"诊断已复制，可粘贴查看完整原因";
}
- (void)showHistory {
    if (!self.historyWindow) {
        self.historyWindow = [[DetailWindow alloc] initWithContentRect:NSMakeRect(0,0,820,470) styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable backing:NSBackingStoreBuffered defer:NO]; self.historyWindow.title = @"CodexWeekly · 每日记录"; self.historyWindow.delegate = self; self.historyWindow.releasedWhenClosed = NO; self.historyWindow.minSize = NSMakeSize(820,380); self.historyWindow.appearance = self.window.appearance;
        NSView *view = self.historyWindow.contentView; self.historySummary = [NSTextField labelWithString:@""]; self.historySummary.frame = NSMakeRect(20,420,780,26); self.historySummary.autoresizingMask = NSViewWidthSizable | NSViewMinYMargin; [view addSubview:self.historySummary];
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(20,92,780,318)]; scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable; scroll.hasVerticalScroller = YES;
        self.table = [[NSTableView alloc] initWithFrame:scroll.bounds]; self.table.delegate = self; self.table.dataSource = self; self.table.rowHeight = 28; self.table.usesAlternatingRowBackgroundColors = YES;
        NSArray *columns = @[@[@"date",@"日期",@108],@[@"observedQuotaPoints",@"采样增长（百分点）",@148],@[@"lastUsedPercent",@"末次重置后已用",@108],@[@"tokens",@"服务端每日 token",@162],@[@"note",@"额度记录",@218]];
        for (NSArray *c in columns) { NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:c[0]]; column.title = c[1]; column.width = [c[2] doubleValue]; [self.table addTableColumn:column]; } scroll.documentView = self.table; [view addSubview:scroll];
        NSTextField *note = [NSTextField wrappingLabelWithString:@"额度是本机采样到的长周期消耗下限；首次启动、跨午夜和重置附近可能漏计。Token 保留服务端日期，可能延迟；“—”表示未返回，不等于 0。"];
        note.frame = NSMakeRect(20,46,590,40); note.font = [NSFont systemFontOfSize:11]; note.textColor = NSColor.secondaryLabelColor; note.autoresizingMask = NSViewWidthSizable; [view addSubview:note];
        NSButton *export = [NSButton buttonWithTitle:@"导出 CSV" target:self action:@selector(exportCSV)]; export.frame = NSMakeRect(650,48,145,30); export.autoresizingMask = NSViewMinXMargin; [view addSubview:export];
        NSButton *folder = [NSButton buttonWithTitle:@"打开记录目录" target:self action:@selector(openDataDirectory)]; folder.frame = NSMakeRect(18,10,140,28); [view addSubview:folder]; [self.historyWindow center];
        NSButton *analysis = [NSButton buttonWithTitle:@"HTML 用量分析" target:self action:@selector(showAnalysis)]; analysis.frame = NSMakeRect(170,10,145,28); [view addSubview:analysis];
    } [self reloadHistory]; [NSApp activateIgnoringOtherApps:YES]; [self.historyWindow makeKeyAndOrderFront:nil];
}
- (void)reloadHistory {
    self.rows = [self.history rowsForAccount:self.usage[@"accountKey"]]; [self.table reloadData]; NSDictionary *summary = [self currentTokenSummary];
    self.historySummary.stringValue = [NSString stringWithFormat:@"当前账户 · %lu 个日期 · 累计 token %@%@",(unsigned long)self.rows.count,Number(summary[@"lifetimeTokens"]),self.readError ? @" · 数据已过期" : @""];
}
- (NSDictionary *)currentTokenSummary {
    NSMutableDictionary *summary = [self.history.data[@"accounts"][self.usage[@"accountKey"] ?: @""][@"tokenSummary"] mutableCopy] ?: [NSMutableDictionary dictionary];
    NSDictionary *fresh = self.usage[@"tokens"][@"summary"];
    for (NSString *key in fresh) if ([fresh[key] isKindOfClass:NSNumber.class]) summary[key] = fresh[key];
    return summary;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView { return self.rows.count; }
- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)index {
    NSDictionary *r = self.rows[index]; NSString *key = column.identifier, *value;
    if ([key isEqual:@"observedQuotaPoints"]) value = r[key] ? [NSString stringWithFormat:@"%.2f",[r[key] doubleValue]] : @"—";
    else if ([key isEqual:@"lastUsedPercent"]) value = r[key] ? [NSString stringWithFormat:@"%@%%",Number(r[key])] : @"—";
    else if ([key isEqual:@"tokens"]) value = Number(r[key]);
    else if ([key isEqual:@"note"]) value = [r[@"quotaChanged"] boolValue] ? @"周期有变，仅记录快照" : r[@"samples"] ? [NSString stringWithFormat:@"部分记录 · %@ 次%@",Number(r[@"samples"]),r[@"resetObserved"] ? @" · 跨重置" : r[@"gapObserved"] ? @" · 有间断" : @""] : @"无额度采样";
    else value = r[key] ?: @"—";
    NSTextField *label = [tableView makeViewWithIdentifier:key owner:self]; if (!label) { label = [NSTextField labelWithString:@""]; label.identifier = key; label.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular]; } label.stringValue = value; label.toolTip = value; return label;
}
- (void)exportCSV {
    if (!self.usage[@"accountKey"]) { self.settingsError = @"当前账户不可用，无法导出历史"; [self updateUI]; return; }
    NSSavePanel *panel = NSSavePanel.savePanel; panel.nameFieldStringValue = [NSString stringWithFormat:@"CodexWeekly-%@.csv",CWDateKey(NSDate.date)]; NSString *accountKey = self.usage[@"accountKey"];
    [panel beginSheetModalForWindow:self.historyWindow completionHandler:^(NSModalResponse response) { if (response != NSModalResponseOK) return; NSError *error = nil; NSString *csv = [@"\uFEFF" stringByAppendingString:[self.history CSVForAccount:accountKey]]; if (![csv writeToURL:panel.URL atomically:YES encoding:NSUTF8StringEncoding error:&error]) { NSAlert *alert = [NSAlert alertWithError:error]; [alert runModal]; } }];
}
- (void)openDataDirectory { [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:self.dataDirectory]]; }
- (NSString *)analysisPathForAccount:(NSString *)key { return [[self.dataDirectory stringByAppendingPathComponent:@"analysis"] stringByAppendingPathComponent:[NSString stringWithFormat:@"analysis-%@.html",key ?: @"unavailable"]]; }
- (void)showAnalysis {
    NSString *key = self.usage[@"accountKey"], *path = [self analysisPathForAccount:key];
    if (!key) { self.settingsError = @"当前账户不可用，无法打开分析"; [self updateUI]; return; }
    UsageHistory *history = self.history;
    NSDictionary *current = self.lastRefresh ? @{@"used":self.usage[@"long"][@"usedPercent"],@"at":@(self.lastRefresh.timeIntervalSince1970),@"date":CWDateKey(self.lastRefresh),@"duration":self.usage[@"long"][@"windowDurationMins"],@"reset":self.usage[@"long"][@"resetsAt"],@"source":self.readError ? @"cached" : @"refresh",@"limitId":self.usage[@"limitId"]} : nil;
    // Queue behind an in-progress refresh so a manual export sees that save.
    dispatch_async(self.historyQueue, ^{
        NSMutableDictionary *profile = [history.data[@"accounts"][key] mutableCopy];
        if (current) profile[@"currentQuota"] = current;
        NSError *error = nil;
        BOOL written = CWWriteAnalysis(profile,NSBundle.mainBundle.resourcePath,path,&error);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.stopping || ![key isEqual:self.usage[@"accountKey"]]) return;
            self.settingsError = error.localizedDescription;
            if (!written) { [self updateUI]; return; }
            [NSWorkspace.sharedWorkspace openURL:[NSURL fileURLWithPath:path]];
        });
    });
}
@end

static int SendTestNotification(void) {
    [NSApplication sharedApplication];
    UNUserNotificationCenter *center = UNUserNotificationCenter.currentNotificationCenter;
    __attribute__((objc_precise_lifetime)) AppDelegate *delegate = [AppDelegate new];
    center.delegate = delegate;
    __block BOOL finished = NO;
    __block int result = 1;
    NSString *identifier = [@"icon-check-" stringByAppendingString:NSUUID.UUID.UUIDString];
    [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
        if (settings.authorizationStatus != UNAuthorizationStatusAuthorized) {
            fprintf(stderr, "Notification permission is not authorized; settings unchanged.\n");
            dispatch_async(dispatch_get_main_queue(), ^{ finished = YES; });
            return;
        }
        UNMutableNotificationContent *content = [UNMutableNotificationContent new];
        content.title = @"CodexWeekly · 正式程序图标测试";
        content.body = @"这条通知由当前正式程序直接发送。请查看左侧是否为无银边的黑灰编织结。";
        content.sound = UNNotificationSound.defaultSound;
        [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:[UNNotificationRequest requestWithIdentifier:identifier content:content trigger:nil] withCompletionHandler:^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (error) fprintf(stderr, "Notification failed: %s\n", error.localizedDescription.UTF8String);
                else { printf("Notification accepted: %s\n", identifier.UTF8String); result = 0; }
                finished = YES;
            });
        }];
    }];
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:15];
    while (!finished && deadline.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.1]];
    if (!finished) { fprintf(stderr, "Timed out waiting for notification service.\n"); return 2; }
    return result;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if ([NSProcessInfo.processInfo.arguments containsObject:@"--test-notification"]) return SendTestNotification();
        for (NSRunningApplication *app in [NSRunningApplication runningApplicationsWithBundleIdentifier:@"local.codexweekly.app"]) if (app.processIdentifier != NSProcessInfo.processInfo.processIdentifier) { [NSWorkspace.sharedWorkspace openURL:app.bundleURL]; return 0; }
        AppDelegate *delegate = [AppDelegate new]; NSApplication.sharedApplication.delegate = delegate; return NSApplicationMain(argc,argv);
    }
}
