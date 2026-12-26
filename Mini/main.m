#import <Cocoa/Cocoa.h>

// Both entry points display the same window and share its history and refresh timer.
int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        NSURL *folder = NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent;
        NSURL *app = [folder URLByAppendingPathComponent:@"CodexWeekly.app"];
        NSWorkspaceOpenConfiguration *config = [NSWorkspaceOpenConfiguration configuration];
        [NSWorkspace.sharedWorkspace openURLs:@[[NSURL URLWithString:@"codexweekly://mini"]]
                      withApplicationAtURL:app configuration:config
                         completionHandler:^(NSRunningApplication *running, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (error) {
                    NSAlert *alert = [NSAlert new];
                    alert.messageText = @"无法打开 CodexWeekly";
                    alert.informativeText = @"请将 Mini 与 CodexWeekly 2.6.8 或更高版本放在同一目录。";
                    [alert runModal];
                }
                [NSApp terminate:nil];
            });
        }];
        [NSApp run];
    }
    return 0;
}
