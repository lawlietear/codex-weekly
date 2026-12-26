#import <Cocoa/Cocoa.h>

@interface StormDial : NSView
@property(nonatomic, copy) NSMenu *(^menuProvider)(void);
@property(nonatomic) NSImage *art;
@property(nonatomic) NSDictionary *weekly;
@property(nonatomic) NSDate *observed;
@property(nonatomic, copy) NSString *errorText;
- (void)updateDisplay;
@end

