#import <Foundation/Foundation.h>

int main(void) {
    @autoreleasepool {
        NSString *mode = NSProcessInfo.processInfo.environment[@"CW_MOCK_MODE"] ?: @"normal";
        BOOL initialized = NO; NSInteger reads = 0;
        char *line = NULL; size_t size = 0;
        while (getline(&line,&size,stdin) > 0) {
            if ([mode isEqual:@"exit"]) return 3;
            if ([mode isEqual:@"hang"]) { [NSThread sleepForTimeInterval:30]; continue; }
            id m = [NSJSONSerialization JSONObjectWithData:[[NSString stringWithUTF8String:line] dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            NSString *method = m[@"method"]; id result = @{}, error = nil;
            if ([method isEqual:@"initialized"]) { initialized = YES; continue; }
            if ([method isEqual:@"initialize"]) {
                if ([mode isEqual:@"init-error"]) error = @{@"code":@-32600,@"message":@"fixture initialize rejected"};
            } else if (!initialized) error = @{@"code":@-32600,@"message":@"missing initialized"};
            else if ([method isEqual:@"account/rateLimits/read"]) {
                reads++;
                if (m[@"params"]) error = @{@"code":@-32600,@"message":@"unexpected params"};
                else if ([mode isEqual:@"limits-error"]) error = @{@"code":@-1,@"message":@"fixture quota unavailable"};
                else if (([mode isEqual:@"retry"] && reads == 1) || ([mode isEqual:@"check-error"] && reads > 1)) error = @{@"code":@-32603,@"message":@"fixture transport failure"};
                else result = @{@"accountId":([mode isEqual:@"switch"] && reads > 1) ? @"other" : @"fixture",
                                @"rateLimits":@{@"limitId":@"codex",@"primary":@{@"usedPercent":@42,@"windowDurationMins":@10080,@"resetsAt":@1900000000},@"secondary":@{@"usedPercent":@5,@"windowDurationMins":@300,@"resetsAt":@1800000000}}};
            } else if ([method isEqual:@"account/usage/read"]) {
                if ([mode isEqual:@"token-error"]) error = @{@"code":@-32601,@"message":@"unsupported token method"};
                else if ([mode isEqual:@"null-tokens"]) result = @{@"summary":NSNull.null,@"dailyUsageBuckets":NSNull.null};
                else result = @{@"summary":@{@"lifetimeTokens":@123456,@"peakDailyTokens":@9876},@"dailyUsageBuckets":@[@{@"startDate":@"2026-10-12",@"tokens":@4321}]};
            } else if ([method isEqual:@"account/read"]) {
                if (![m[@"params"] isKindOfClass:NSDictionary.class]) error = @{@"code":@-32600,@"message":@"missing params"};
                else result = @{@"account":@{@"type":@"chatgpt",@"id":@"fixture"}};
            } else if ([method isEqual:@"thread/list"]) {
                if ([mode hasPrefix:@"activity-limit-"]) {
                    BOOL archive=[m[@"params"][@"archived"] boolValue];
                    NSInteger start=archive ? 960 : [m[@"params"][@"cursor"] integerValue];
                    NSInteger end=archive ? ([mode hasSuffix:@"exact"] ? 1000 : 1060) : MIN(960,start+100);
                    NSMutableArray *rows=[NSMutableArray array];
                    NSNumber *now=@(NSDate.date.timeIntervalSince1970);
                    for (NSInteger i=start;i<end;i++) [rows addObject:@{@"id":@(i).stringValue,@"updatedAt":now}];
                    result=@{@"data":rows,@"nextCursor":end<960 ? @(end).stringValue : NSNull.null};
                }
                else if ([mode isEqual:@"thread-error"]) error = @{@"code":@-32601,@"message":@"thread listing unavailable"};
                else result = @{@"data":@[@{@"id":[m[@"params"][@"archived"] boolValue] ? @"old-task" : @"task",@"name":@"修复额度统计",@"cwd":@"/example/project",@"updatedAt":@(NSDate.date.timeIntervalSince1970)}],@"nextCursor":NSNull.null};
            }
            if ([mode isEqual:@"legacy"] && [method isEqual:@"account/rateLimits/read"] && !error) { NSMutableDictionary *old = [result mutableCopy]; [old removeObjectForKey:@"accountId"]; result = old; }
            NSDictionary *response = error ? @{@"id":m[@"id"],@"error":error} : @{@"id":m[@"id"],@"result":result};
            NSData *data = [NSJSONSerialization dataWithJSONObject:response options:0 error:nil]; fwrite(data.bytes,1,data.length,stdout); fputc('\n',stdout); fflush(stdout);
        }
        free(line);
    } return 0;
}
