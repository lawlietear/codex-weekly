#import <Foundation/Foundation.h>
#import "../Sources/Usage.h"
#import "../Sources/Analysis.h"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 5) return 2;
        NSData *bytes = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
        NSDictionary *fixture = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
        UsageHistory *history = [[UsageHistory alloc] initWithPath:[NSString stringWithUTF8String:argv[2]]];
        for (NSDictionary *event in fixture[@"events"]) {
            NSMutableDictionary *usage = [event[@"usage"] mutableCopy];
            usage[@"long"] = @{@"usedPercent":usage[@"usedPercent"],@"resetsAt":usage[@"resetsAt"],@"windowDurationMins":usage[@"windowDurationMins"]};
            NSDate *date = [NSDate dateWithTimeIntervalSince1970:[event[@"at"] doubleValue]];
            if ([event[@"observation"] boolValue]) { if (![history observeUsage:usage at:date error:nil]) return 1; }
            else if ([history isRecordDueAt:date account:usage[@"accountKey"]] && ![history recordUsage:usage at:date error:nil]) return 1;
        }
        return CWWriteAnalysis(history.data[@"accounts"][fixture[@"reportAccount"]],[NSString stringWithUTF8String:argv[4]],[NSString stringWithUTF8String:argv[3]],nil) ? 0 : 1;
    }
}
