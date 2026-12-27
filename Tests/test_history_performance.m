#import <Foundation/Foundation.h>
#import "Usage.h"
#import <JavaScriptCore/JavaScriptCore.h>
#import <time.h>

static double Stamp(NSString *value) {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    return [formatter dateFromString:value].timeIntervalSince1970;
}

static BOOL WriteJSON(NSDictionary *data, NSString *path) {
    NSData *bytes = [NSJSONSerialization dataWithJSONObject:data options:NSJSONWritingPrettyPrinted error:nil];
    return [bytes writeToFile:path atomically:YES];
}

static NSDictionary *SeedHistory(double oldAt) {
    double reset = Stamp(@"2026-11-06 23:05:00");
    double oldBaselineAt = Stamp(@"2026-10-30 23:50:00");
    NSDictionary *last = @{@"date":@"2026-10-30",@"at":@(oldAt),@"used":@20,@"reset":@(reset),@"duration":@10080,@"limitId":@"codex"};
    NSDictionary *legacy = @{@"id":@"legacy-event",@"date":@"2026-10-24",@"at":@(Stamp(@"2026-10-24 12:00:00")),
        @"observedAt":@(Stamp(@"2026-10-24 12:01:00")), @"previousAt":@(Stamp(@"2026-10-24 11:59:00")),
        @"previousResetAt":@(Stamp(@"2026-10-31 11:59:00")), @"newResetAt":@(Stamp(@"2026-10-31 12:00:00")),
        @"beforeUsed":@88,@"afterUsed":@0,@"limitId":@"codex"};
    NSDictionary *priorTask = @{@"id":@"older",@"title":@"既有任务",@"project":@"demo",@"cwd":@"/synthetic/demo",
        @"updatedDay":@"2026-10-29",@"updatedAt":@(Stamp(@"2026-10-29 10:00:00"))};
    NSDictionary *priorActivity = @{@"id":@"newer",@"title":@"旧标题",@"project":@"demo",@"cwd":@"/synthetic/demo",
        @"date":@"2026-10-31",@"updatedDay":@"2026-10-31",@"updatedAt":@(Stamp(@"2026-10-31 00:04:00")),
        @"firstObservedAt":@(Stamp(@"2026-10-31 00:04:00")) ,@"lastObservedAt":@(Stamp(@"2026-10-31 00:04:00")) ,@"inferred":@NO};
    NSDictionary *profile = @{
        @"days":@{@"2026-10-30":@{@"date":@"2026-10-30",@"firstAt":@(oldAt),@"lastAt":@(oldAt),@"lastUsedPercent":@20,
            @"longDurationMins":@10080,@"limitId":@"codex",@"samples":@1,@"observedQuotaPoints":@0,@"partial":@YES}},
        @"lastSample":last,
        @"hourlySamples":@{[NSString stringWithFormat:@"%.0f",floor(oldAt/3600)]:last},
        @"sessionQuotaSamples":@{@"legacy:1":@{@"at":@(oldAt-3600),@"used":@18,@"reset":@(reset),@"duration":@10080,@"limitId":@"codex",@"source":@"session"}},
        @"quotaBaselines":@{@"2026-10-31":@{@"at":@(oldBaselineAt),@"date":@"2026-10-30",@"used":@19,
            @"reset":@(Stamp(@"2026-11-06 23:50:00")) ,@"duration":@10080,@"limitId":@"codex"}},
        @"resetEvents":@{@"legacy-event":legacy},
        @"activity":@{@"threads":@[priorTask]},
        @"activityDays":@{@"2026-10-31":@{
            @"newer":priorActivity,
            @"retained":@{@"id":@"retained",@"title":@"保留记录",@"date":@"2026-10-31",@"updatedDay":@"2026-10-31",@"updatedAt":@(Stamp(@"2026-10-31 00:04:00"))}
        }},
        @"tokenSummary":@{@"lifetimeTokens":@700,@"promptTokens":@250}
    };
    NSDictionary *other = @{@"days":@{@"2026-10-30":@{@"date":@"2026-10-30",@"tokens":@12}},
        @"tokenSummary":@{@"lifetimeTokens":@12},
        @"activityDays":@{@"2026-10-30":@{@"other":@{@"id":@"other",@"date":@"2026-10-30"}}}};
    return @{@"version":@1,@"accounts":@{@"a":profile,@"b":other}};
}

static NSMutableDictionary *Usage(double now) {
    NSDictionary *oldSession = @{@"at":@(Stamp(@"2026-10-31 11:59:00")) ,@"used":@90,
        @"reset":@(Stamp(@"2026-10-31 12:00:00")) ,@"duration":@10080,@"limitId":@"codex",@"source":@"session"};
    NSDictionary *newSession = @{@"at":@(Stamp(@"2026-10-31 12:00:00")) ,@"used":@0,
        @"reset":@(Stamp(@"2026-11-07 12:00:00")) ,@"duration":@10080,@"limitId":@"codex",@"source":@"session"};
    NSDictionary *thread = @{@"id":@"newer",@"title":@"本次任务",@"project":@"demo",@"cwd":@"/synthetic/demo",
        @"updatedDay":@"2026-10-31",@"updatedAt":@(now)};
    return [@{@"accountKey":@"a",@"limitId":@"codex",@"usedPercent":@2,
        @"resetsAt":@(Stamp(@"2026-11-07 12:00:00")) ,@"windowDurationMins":@10080,
        @"shortTermUsedPercent":@3,@"long":@{@"usedPercent":@2,@"resetsAt":@(Stamp(@"2026-11-07 12:00:00")) ,@"windowDurationMins":@10080},
        @"sessionQuotaSamples":@[oldSession,newSession,newSession],
        @"tokens":@{@"summary":@{@"lifetimeTokens":@1000},@"dailyUsageBuckets":@[@{@"startDate":@"2026-10-30",@"tokens":@500}]},
        @"activity":@{@"updatedAt":@(now),@"threads":@[thread]}} mutableCopy];
}

static BOOL ReplaceParentWithFile(NSString *directory, NSString *backup) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm moveItemAtPath:directory toPath:backup error:nil]) return NO;
    return [@"block" writeToFile:directory atomically:YES encoding:NSUTF8StringEncoding error:nil];
}

static BOOL RestoreParent(NSString *directory, NSString *backup) {
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm removeItemAtPath:directory error:nil]) return NO;
    return [fm moveItemAtPath:backup toPath:directory error:nil];
}

static BOOL CheckFailureAndRetry(NSString *directory, NSDictionary *seed, NSMutableDictionary *usage, double at, BOOL observe) {
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm removeItemAtPath:directory error:nil];
    [fm createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path = [directory stringByAppendingPathComponent:@"history.json"];
    if (!WriteJSON(seed,path)) return NO;
    NSData *originalBytes = [NSData dataWithContentsOfFile:path];
    UsageHistory *history = [[UsageHistory alloc] initWithPath:path];
    NSDictionary *oldData = history.data;
    NSDictionary *oldProfile = history.data[@"accounts"][@"a"];
    NSDictionary *oldSecondProfile = history.data[@"accounts"][@"b"];
    NSData *oldState = [NSJSONSerialization dataWithJSONObject:oldData options:NSJSONWritingSortedKeys error:nil];
    NSDictionary *oldSnapshot = [NSJSONSerialization JSONObjectWithData:oldState options:NSJSONReadingMutableContainers error:nil];
    NSDictionary *inputSnapshot = [NSJSONSerialization JSONObjectWithData:[NSJSONSerialization dataWithJSONObject:usage options:0 error:nil] options:NSJSONReadingMutableContainers error:nil];
    NSString *backup = [directory stringByAppendingString:@".backup"];
    if (!ReplaceParentWithFile(directory,backup)) return NO;
    NSError *error = nil;
    BOOL saved = observe ? [history observeUsage:usage at:[NSDate dateWithTimeIntervalSince1970:at] error:&error]
                         : [history recordUsage:usage at:[NSDate dateWithTimeIntervalSince1970:at] error:&error];
    if (!RestoreParent(directory,backup)) return NO;
    NSData *afterState = [NSJSONSerialization dataWithJSONObject:history.data options:NSJSONWritingSortedKeys error:nil];
    NSData *inputAfter = [NSJSONSerialization dataWithJSONObject:usage options:0 error:nil];
    if (saved || !error || history.data != oldData || history.data[@"accounts"][@"a"] != oldProfile ||
        history.data[@"accounts"][@"b"] != oldSecondProfile ||
        ![oldState isEqual:afterState] || ![originalBytes isEqual:[NSData dataWithContentsOfFile:path]] ||
        ![inputSnapshot isEqual:[NSJSONSerialization JSONObjectWithData:inputAfter options:NSJSONReadingMutableContainers error:nil]]) return NO;
    BOOL retried = observe ? [history observeUsage:usage at:[NSDate dateWithTimeIntervalSince1970:at] error:nil]
                           : [history recordUsage:usage at:[NSDate dateWithTimeIntervalSince1970:at] error:nil];
    if (!retried || history.data[@"accounts"][@"a"] == oldProfile) return NO;
    NSData *oldStateAfterRetry = [NSJSONSerialization dataWithJSONObject:oldData options:NSJSONWritingSortedKeys error:nil];
    if (![oldState isEqual:oldStateAfterRetry] ||
        ![oldProfile isEqual:oldSnapshot[@"accounts"][@"a"]] ||
        ![oldSecondProfile isEqual:oldSnapshot[@"accounts"][@"b"]] ||
        ![history.data[@"accounts"][@"b"] isEqual:oldSnapshot[@"accounts"][@"b"]]) return NO;
    NSDictionary *profile = history.data[@"accounts"][@"a"];
    if (!observe) {
        if ([profile[@"quotaBaselines"][@"2026-10-31"][@"used"] doubleValue] != 2 ||
            [profile[@"tokenSummary"][@"lifetimeTokens"] doubleValue] != 1000 ||
            [profile[@"tokenSummary"][@"promptTokens"] doubleValue] != 250 ||
            [profile[@"days"][@"2026-10-30"][@"tokens"] doubleValue] != 500 ||
            ![profile[@"activityDays"][@"2026-10-31"][@"newer"][@"title"] isEqual:@"本次任务"] ||
            !profile[@"activityDays"][@"2026-10-31"][@"retained"] || [profile[@"sessionQuotaSamples"] count] != 3) return NO;
    }
    return YES;
}

static BOOL SameNetPoints(NSDictionary *profile, NSDictionary *quota, NSDate *now) {
    id full = CWQuotaGameStatus(profile,quota,now)[@"netPoints"];
    id slim = CWQuotaGameStatus(nil,quota,now)[@"netPoints"];
    if (full == NSNull.null || slim == NSNull.null) return full == NSNull.null && slim == NSNull.null;
    return [full isKindOfClass:NSNumber.class] && [slim isKindOfClass:NSNumber.class] && [full isEqualToNumber:slim];
}

BOOL CWRunHistoryPerformanceTests(NSString *scratch, NSString *projectRoot) {
    @autoreleasepool {
        setenv("TZ","Asia/Shanghai",1); tzset();
        [NSFileManager.defaultManager createDirectoryAtPath:scratch withIntermediateDirectories:YES attributes:nil error:nil];
        double oldAt = Stamp(@"2026-10-30 23:05:00"), now = Stamp(@"2026-10-31 00:05:00");
        NSDictionary *seed = SeedHistory(oldAt);
        NSMutableDictionary *record = Usage(now);
        if (!CheckFailureAndRetry([scratch stringByAppendingPathComponent:@"record"],seed,record,now,NO)) return NO;
        NSMutableDictionary *observation = Usage(now+300);
        observation[@"usedPercent"] = @5;
        observation[@"long"] = @{@"usedPercent":@5,@"resetsAt":observation[@"resetsAt"],@"windowDurationMins":@10080};
        if (!CheckFailureAndRetry([scratch stringByAppendingPathComponent:@"observe"],seed,observation,now+300,YES)) return NO;

        NSString *analysisPath = [projectRoot stringByAppendingPathComponent:@"Resources/analysis-data.js"];
        JSContext *js = [JSContext new];
        [js evaluateScript:[NSString stringWithContentsOfFile:analysisPath encoding:NSUTF8StringEncoding error:nil]];
        NSString *batchCheck = @"(()=>{const start=Date.parse('2026-10-30T00:00:00')/1000,q=(d,h,u)=>({at:start+d*86400+h*3600,used:u,reset:start+7*86400,duration:10080,limitId:'codex'}),data={hourlySamples:[q(0,0,10),q(0,1,18),q(1,0,30),q(2,0,20),q(2,1,32),q(3,0,33),q(3,1,33),q(4,0,40),{...q(4,1,42),limitId:'other'}]},days=['2026-10-30','2026-11-01','2026-11-02','2026-11-03','2026-11-04'],batch=CWAnalysis.samplingGrowthByDay(data,days);return Object.keys(batch).length===5 && JSON.stringify(days.map(day=>batch[day].points))==='[8,2,0,null,null]' && batch[days[3]].incompatible && !batch[days[4]].incompatible;})()";
        BOOL hasBatch = [[js evaluateScript:@"typeof CWAnalysis.samplingGrowthByDay==='function'"] toBool];
        if (js.exception || (hasBatch && ![[js evaluateScript:batchCheck] toBool])) return NO;

        NSDictionary *profile = SeedHistory(oldAt)[@"accounts"][@"a"];
        NSDictionary *quota = @{@"at":@(now),@"used":@24,@"reset":@(now+5*86400),@"duration":@10080,@"limitId":@"codex"};
        if (!SameNetPoints(profile,quota,[NSDate dateWithTimeIntervalSince1970:now])) return NO;
        if (!SameNetPoints(profile,@{@"at":@(now-4000),@"used":@24,@"reset":@(now+5*86400),@"duration":@10080,@"limitId":@"codex"},
            [NSDate dateWithTimeIntervalSince1970:now])) return NO;
        double crossDay = Stamp(@"2026-10-31 23:59:00");
        if (!SameNetPoints(profile,@{@"at":@(crossDay),@"used":@24,@"reset":@(crossDay+5*86400),@"duration":@10080,@"limitId":@"codex"},
            [NSDate dateWithTimeIntervalSince1970:crossDay+300])) return NO;
        if (!SameNetPoints(@{@"days":@{},@"hourlySamples":@{}},quota,[NSDate dateWithTimeIntervalSince1970:now])) return NO;

        puts("PASS: existing-history record failure preserves root/profile references, nested state, input and disk; retry succeeds");
        puts("PASS: midnight baseline, legacy session import, tokens and activity survive the retry");
        puts("PASS: existing-history observation failure preserves state and input; retry succeeds");
        if (hasBatch) puts("PASS: nonconsecutive days retain prior peaks and distinguish zero, mixed meters and missing data");
        puts("PASS: card netPoints matches full-history calculation for valid, expired, cross-day and separate-account profiles");

        NSString *accountPath = [scratch stringByAppendingPathComponent:@"account-switch/history.json"];
        [NSFileManager.defaultManager createDirectoryAtPath:accountPath.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        if (!WriteJSON(seed,accountPath)) return NO;
        UsageHistory *switched = [[UsageHistory alloc] initWithPath:accountPath];
        NSDictionary *accountA = switched.data[@"accounts"][@"a"];
        NSData *accountAState = [NSJSONSerialization dataWithJSONObject:accountA options:NSJSONWritingSortedKeys error:nil];
        NSMutableDictionary *accountBUsage = Usage(now);
        accountBUsage[@"accountKey"] = @"b";
        if (![switched recordUsage:accountBUsage at:[NSDate dateWithTimeIntervalSince1970:now] error:nil] ||
            ![accountAState isEqual:[NSJSONSerialization dataWithJSONObject:switched.data[@"accounts"][@"a"] options:NSJSONWritingSortedKeys error:nil]] ||
            ![accountAState isEqual:[NSJSONSerialization dataWithJSONObject:accountA options:NSJSONWritingSortedKeys error:nil]]) return NO;
        puts("PASS: writing a second account preserves the other account history and old profile contents");
        return YES;
    }
}
