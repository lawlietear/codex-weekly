#define main app_main
#import "../Sources/main.m"
#undef main
#import "../Sources/SessionQuota.h"
#import <JavaScriptCore/JavaScriptCore.h>

static NSUInteger passed = 0;
@interface RefreshHistory : UsageHistory
@property(atomic) BOOL savedOnWorker;
@end
@implementation RefreshHistory
- (BOOL)recordUsage:(NSDictionary *)usage at:(NSDate *)date error:(NSError **)error {
    self.savedOnWorker = !NSThread.isMainThread;
    return [super recordUsage:usage at:date error:error];
}
@end
BOOL CWRunHistoryPerformanceTests(NSString *scratch, NSString *projectRoot);
static void Check(BOOL ok, NSString *name) { if (!ok) { fprintf(stderr,"FAIL: %s\n",name.UTF8String); exit(1); } printf("PASS: %s\n",name.UTF8String); passed++; }
static NSDate *Date(NSString *s) { NSDateFormatter *f = [NSDateFormatter new]; f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; f.dateFormat = @"yyyy-MM-dd HH:mm:ss"; return [f dateFromString:s]; }
static NSMutableDictionary *Usage(double used, long reset, NSString *key) {
    return [@{@"accountKey":key,@"limitId":@"codex",@"long":@{@"usedPercent":@(used),@"resetsAt":@(reset),@"windowDurationMins":@10080}} mutableCopy];
}
static NSDictionary *Read(NSString *path, NSString *mode, NSError **error) {
    setenv("CW_MOCK_MODE",mode.UTF8String,1); CodexUsageReader *r = [CodexUsageReader new]; r.cliPath = path; return [r readUsage:error];
}
static void RunCumulativeRegressionTests(JSContext *js) {
    NSUInteger startCount = passed;
    [js evaluateScript:@"var t=Date.parse('2026-10-12T00:00:00')/1000; var q=(at,used,start,limit='codex')=>({at:t+at,used,reset:t+start+604800,duration:10080,limitId:limit}); var sum=rows=>CWAnalysis.cumulativeQuota({hourlySamples:rows},'2026-10-12','2026-10-18').points;"];
    Check([[js evaluateScript:@"sum([q(3600,30,0),q(7200,50,0),q(10800,80,0)])===80"] toBool],@"same-cycle 30-to-50-to-80 growth counts only the cumulative 80 points");
    Check([[js evaluateScript:@"sum([q(3600,30,0),q(7200,50,1),q(10800,80,0)])===80"] toBool],@"one-second reset-date oscillation does not lose same-cycle growth");
    Check([[js evaluateScript:@"sum([q(3600,30,0),q(7200,50,0),q(10800,40,0),q(14400,55,0)])===55 && sum([q(3600,50,0),q(90000,20,86400)])===70"] toBool],@"counter recovery preserves its peak and a real new cycle adds usage without a zero reading");
    Check([[js evaluateScript:@"CWAnalysis.cumulativeQuota({hourlySamples:[q(90000,50,0),q(93600,60,0)]},'2026-10-13','2026-10-13').points===10 && CWAnalysis.cumulativeQuota({hourlySamples:[q(90000,50,86400)]},'2026-10-13','2026-10-13').points===50"] toBool],@"period boundaries omit old-cycle balance and include a cycle starting inside the range");
    [js evaluateScript:@"var lt=Date.parse('2026-10-12T00:00:00')/1000, lq=(at,used,cycle,limit='codex')=>({at:lt+at,used,reset:lt+cycle+604800,duration:10080,limitId:limit}), le={id:'reset-a',limitId:'codex',at:lt+86400,observedAt:lt+90000,previousAt:lt+86400-60,previousResetAt:lt+604800,newResetAt:lt+86400+604800,beforeUsed:80,afterUsed:12,date:'2026-10-13'}, ld={hourlySamples:[lq(3600,30,0)],resetEvents:[le]}, lqAfter=lq(90000,12,86400);"];
    Check([[js evaluateScript:@"CWAnalysis.cumulativeQuota(ld,'2026-10-12','2026-10-18').points===92"] toBool],@"ledger before-used fills the old-cycle tail and after-used contributes the new cycle");
    Check([[js evaluateScript:@"CWAnalysis.cumulativeQuota({hourlySamples:[lq(3600,30,0),lqAfter],currentQuota:{...lqAfter,source:'refresh'},resetEvents:[le,{...le,id:'duplicate'}]},'2026-10-12','2026-10-18').points===92"] toBool],@"duplicate ledger events, hourly samples, and current readings count once");
    Check([[js evaluateScript:@"CWAnalysis.cumulativeQuota({resetEvents:[{at:lt+86400,limitId:'codex',newResetAt:lt+86400+604800,beforeUsed:null,afterUsed:null,previousAt:null}]},'2026-10-12','2026-10-18').points===null"] toBool],@"invalid ledger observations do not become zero usage");
    Check([[js evaluateScript:@"CWAnalysis.cumulativeQuota({currentQuota:{...lqAfter,source:'cached'}},'2026-10-12','2026-10-18').points===null"] toBool],@"cached current quota does not contribute cumulative usage");
    Check([[js evaluateScript:@"CWAnalysis.cumulativeQuota({hourlySamples:[{...lqAfter,duration:300}]},'2026-10-12','2026-10-18').points===null"] toBool],@"non-week quotas do not contribute cumulative usage");
    Check([[js evaluateScript:@"CWAnalysis.cumulativeQuota({hourlySamples:[lq(3600,30,0),lq(7200,40,0,'other')]},'2026-10-12','2026-10-18').incompatible"] toBool],@"incompatible quota meters are rejected rather than mixed");
    [js evaluateScript:@"var monthLedger={hourlySamples:[{at:Date.parse('2026-09-30T12:00:00')/1000,used:35,reset:Date.parse('2026-10-04T00:00:00')/1000,duration:10080,limitId:'codex'},{at:Date.parse('2026-10-02T01:00:00')/1000,used:8,reset:Date.parse('2026-10-08T00:00:00')/1000,duration:10080,limitId:'codex'},{at:Date.parse('2026-10-03T01:00:00')/1000,used:20,reset:Date.parse('2026-10-08T00:00:00')/1000,duration:10080,limitId:'codex'}],resetEvents:[{id:'month-end',limitId:'codex',at:Date.parse('2026-10-01T00:00:00')/1000,observedAt:Date.parse('2026-10-02T01:00:00')/1000,previousAt:Date.parse('2026-09-30T23:59:00')/1000,previousResetAt:Date.parse('2026-10-04T00:00:00')/1000,newResetAt:Date.parse('2026-10-08T00:00:00')/1000,beforeUsed:70,afterUsed:8,date:'2026-10-01'}]};"];
    Check([[js evaluateScript:@"CWAnalysis.cumulativeQuota(monthLedger,'2026-09-01','2026-09-30').points===70 && CWAnalysis.cumulativeQuota(monthLedger,'2026-10-01','2026-10-31').points===20"] toBool],@"month-end reset assigns old-cycle growth to previousAt and keeps it out of October");
    [js evaluateScript:@"var exBase=Date.parse('2026-10-30T00:00:00')/1000, exq=(day,used,cycle,limit='codex')=>({at:exBase+day*86400+3600,used,reset:exBase+cycle*86400+604800,duration:10080,limitId:limit}), exPositive={today:'2026-11-02',hourlySamples:[exq(0,20,0),exq(1,20,1),exq(2,20,2),exq(3,20,3)],resetEvents:[{date:'2026-10-31',netPoints:999,netUpper:1000}]}, exNegative={today:'2026-11-02',hourlySamples:[exq(0,40,0),exq(2,50,0)]}, exUnknown={today:'2026-11-02'}, exIncompatible={today:'2026-11-02',hourlySamples:[exq(0,20,0),exq(1,20,1,'other')]};"];
    Check([[js evaluateScript:@"(()=>{const r=CWAnalysis.cumulativeExcess(exPositive,'2026-10-30','2026-11-05');return r.points===80 && r.referenceDays===4 && Math.abs(r.referencePoints-400/7)<1e-9 && Math.abs(r.netPoints-(80-400/7))<1e-9 && r.partial && !r.incompatible;})()"] toBool],@"cumulative difference uses four inclusive natural days across the week and month boundary, independent of ledger gain");
    Check([[js evaluateScript:@"(()=>{const r=CWAnalysis.cumulativeExcess(exNegative,'2026-10-30','2026-11-02');return r.points===50 && r.referenceDays===4 && Math.abs(r.netPoints-(50-400/7))<1e-9 && r.partial;})()"] toBool],@"incomplete negative difference remains a lower bound");
    Check([[js evaluateScript:@"(()=>{const u=CWAnalysis.cumulativeExcess(exUnknown,'2026-10-30','2026-11-05'),i=CWAnalysis.cumulativeExcess(exIncompatible,'2026-10-30','2026-11-02');return u.referenceDays===4 && Math.abs(u.referencePoints-400/7)<1e-9 && u.points===null && u.netPoints===null && i.incompatible && i.points===null && i.netPoints===null;})()"] toBool],@"unknown and incompatible cumulative differences never become zero");
    printf("Cumulative usage regression checks: %lu passed\n",(unsigned long)(passed-startCount));
}
static void RunQuotaUnificationTests(JSContext *js, NSString *root) {
    NSUInteger startCount = passed;
    NSString *fixturePath = [root stringByAppendingPathComponent:@"Tests/fixtures/quota-unification.json"];
    NSData *bytes = [NSData dataWithContentsOfFile:fixturePath]; NSError *error = nil;
    NSDictionary *fixture = bytes ? [NSJSONSerialization JSONObjectWithData:bytes options:0 error:&error] : nil;
    Check([fixture isKindOfClass:NSDictionary.class] && [fixture[@"cycleCases"] isKindOfClass:NSArray.class], @"shared quota regression fixture loads");
    JSValue *analysis = [js evaluateScript:@"CWAnalysis"];
    double dailyReference = [[analysis[@"DAILY_REFERENCE"] toNumber] doubleValue];
    Check(fabs(dailyReference - 100.0 / 7.0) < 1e-12, @"daily reference is the exact 100 divided by 7 value");
    for (NSDictionary *testCase in fixture[@"cycleCases"]) {
        NSArray *range = testCase[@"range"];
        JSValue *data = [JSValue valueWithObject:testCase[@"data"] inContext:js];
        NSDictionary *expected = testCase[@"expected"];
        NSArray *cycles = [[analysis[@"quotaCycles"] callWithArguments:@[data]] toArray];
        NSDictionary *actual = [[analysis[@"cumulativeQuota"] callWithArguments:@[data,range[0],range[1]]] toDictionary];
        BOOL passedCase = [cycles count] == [expected[@"cycles"] unsignedIntegerValue] &&
            [actual[@"points"] isKindOfClass:NSNumber.class] &&
            fabs([actual[@"points"] doubleValue] - [expected[@"points"] doubleValue]) < 1e-9;
        if (expected[@"resetEvents"]) {
            NSArray *events = [[analysis[@"resetHistory"] callWithArguments:@[data]] toArray];
            passedCase &= events.count == [expected[@"resetEvents"] unsignedIntegerValue];
        }
        if (expected[@"samplingGrowth"]) {
            NSDictionary *growth = [[analysis[@"samplingGrowth"] callWithArguments:@[data,range[0]]] toDictionary];
            passedCase &= [growth[@"points"] isKindOfClass:NSNumber.class] &&
                fabs([growth[@"points"] doubleValue] - [expected[@"samplingGrowth"] doubleValue]) < 1e-9;
        }
        if (expected[@"septemberPoints"]) {
            NSDictionary *september = [[analysis[@"cumulativeQuota"] callWithArguments:@[data,@"2026-09-01",@"2026-09-30"]] toDictionary];
            passedCase &= [september[@"points"] isKindOfClass:NSNumber.class] &&
                fabs([september[@"points"] doubleValue] - [expected[@"septemberPoints"] doubleValue]) < 1e-9;
        }
        Check(passedCase, [NSString stringWithFormat:@"shared quota case: %@",testCase[@"name"]]);
    }
    for (NSDictionary *testCase in fixture[@"resetHistoryCases"]) {
        JSValue *data = [JSValue valueWithObject:testCase[@"data"] inContext:js];
        NSArray *events = [[analysis[@"resetHistory"] callWithArguments:@[data]] toArray];
        NSDictionary *expected = testCase[@"expected"];
        NSDictionary *event = events.firstObject;
        BOOL passedCase = events.count == 1 && event != nil;
        for (NSString *field in @[@"kind", @"status", @"previousCycleAt"]) {
            if (expected[field]) passedCase &= [event[field] isEqual:expected[field]];
        }
        for (NSString *field in @[@"elapsedDays", @"costPoints", @"netPoints"]) {
            if (expected[field]) passedCase &= fabs([event[field] doubleValue]-[expected[field] doubleValue])<1e-9;
        }
        Check(passedCase, [NSString stringWithFormat:@"shared reset history case: %@",testCase[@"name"]]);
    }
    for (NSDictionary *testCase in fixture[@"referenceCases"]) {
        NSInteger elapsedDays = [testCase[@"elapsedDays"] integerValue];
        NSString *start = @"2026-10-12";
        NSString *end = [[analysis[@"addDays"] callWithArguments:@[start,@(elapsedDays-1)]] toString];
        NSTimeInterval reset = 1791734400 + 604800;
        NSDictionary *sample = @{ @"at":@1791738000, @"used":testCase[@"used"], @"reset":@(reset), @"duration":@10080, @"limitId":@"codex" };
        NSDictionary *dataObject = @{ @"today":end, @"hourlySamples":@[sample] };
        JSValue *data = [JSValue valueWithObject:dataObject inContext:js];
        NSDictionary *actual = [[analysis[@"cumulativeExcess"] callWithArguments:@[data,start,end]] toDictionary];
        BOOL passedCase = [actual[@"referenceDays"] integerValue] == elapsedDays &&
            fabs([actual[@"netPoints"] doubleValue] - [testCase[@"expectedDifference"] doubleValue]) < 1e-9;
        NSDictionary *quota = @{ @"at":@1791738000, @"used":testCase[@"used"],
            @"reset":@(1791738000 + (7-elapsedDays)*86400), @"duration":@10080,
            @"limitId":@"codex", @"source":@"refresh" };
        if (elapsedDays < 7) {
            JSValue *gameData = [JSValue valueWithObject:@{@"today":start,@"hourlySamples":@[]} inContext:js];
            NSDictionary *game = [[analysis[@"quotaGameStatus"] callWithArguments:@[gameData,[JSValue valueWithObject:quota inContext:js],@1791738000]] toDictionary];
            passedCase &= fabs([game[@"delayDays"] doubleValue]-elapsedDays)<1e-9 &&
                fabs([game[@"netPoints"] doubleValue]-[testCase[@"expectedDifference"] doubleValue])<1e-9;
        }
        Check(passedCase, [NSString stringWithFormat:@"daily reference case: %@ days",@(elapsedDays)]);
    }
    for (NSDictionary *testCase in fixture[@"legacyDailyCases"]) {
        NSArray *range = testCase[@"range"];
        JSValue *data = [JSValue valueWithObject:testCase[@"data"] inContext:js];
        NSDictionary *expected = testCase[@"expected"];
        NSArray *readings = [[analysis[@"quotaReadings"] callWithArguments:@[data]] toArray];
        NSArray *cycles = [[analysis[@"quotaCycles"] callWithArguments:@[data]] toArray];
        NSDictionary *actual = [[analysis[@"cumulativeQuota"] callWithArguments:@[data,range[0],range[1]]] toDictionary];
        Check(readings.count == [expected[@"readings"] unsignedIntegerValue] &&
              cycles.count == [expected[@"cycles"] unsignedIntegerValue] &&
              [actual[@"points"] isKindOfClass:NSNumber.class] &&
              fabs([actual[@"points"] doubleValue]-[expected[@"points"] doubleValue])<1e-9,
              [NSString stringWithFormat:@"shared legacy daily quota case: %@",testCase[@"name"]]);
    }
    for (NSDictionary *testCase in fixture[@"dailyCases"]) {
        JSValue *data = [JSValue valueWithObject:testCase[@"data"] inContext:js];
        JSValue *quota = [JSValue valueWithObject:testCase[@"quota"] inContext:js];
        NSDictionary *expected = testCase[@"expected"];
        NSDictionary *actual = [[analysis[@"dailyQuotaStatus"] callWithArguments:@[data,quota,testCase[@"today"]]] toDictionary];
        BOOL passedCase = [actual[@"kind"] isEqual:expected[@"kind"]];
        if ([expected[@"value"] isKindOfClass:NSNumber.class]) {
            passedCase &= [actual[@"value"] isKindOfClass:NSNumber.class] &&
                fabs([actual[@"value"] doubleValue] - [expected[@"value"] doubleValue]) < 1e-9;
        } else {
            passedCase &= [actual[@"value"] isEqual:NSNull.null];
        }
        if (expected[@"labelContains"]) passedCase &= [actual[@"label"] containsString:expected[@"labelContains"]];
        if ([expected[@"cycles"] isKindOfClass:NSNumber.class])
            passedCase &= [[analysis[@"quotaCycles"] callWithArguments:@[data]] toArray].count == [expected[@"cycles"] unsignedIntegerValue];
        if ([expected[@"resetEvents"] isKindOfClass:NSNumber.class])
            passedCase &= [[analysis[@"resetHistory"] callWithArguments:@[data]] toArray].count == [expected[@"resetEvents"] unsignedIntegerValue];
        Check(passedCase, [NSString stringWithFormat:@"daily quota case: %@",testCase[@"name"]]);
    }
    printf("Quota unification JavaScriptCore checks: %lu passed\n",(unsigned long)(passed-startCount));
}
static void RunRecordedResetLedgerTests(JSContext *js) {
    NSUInteger startCount = passed;
    [js evaluateScript:@"var recordedBase=Date.parse('2026-10-30T00:00:00')/1000, recordedQ=(day,used,cycle,limit='codex')=>({at:recordedBase+day*86400,used,reset:recordedBase+cycle*86400+604800,duration:10080,limitId:limit}), recordedPair=(days,before,after,limit='codex')=>[recordedQ(.1,0,0,limit),recordedQ(days-1/1440,before,0,limit),recordedQ(days+1/1440,after,days,limit)];"];
    Check(!js.exception, @"recorded reset fixtures use valid weekly quota readings");
    Check([[js evaluateScript:@"(()=>{const e=CWAnalysis.resetHistory({hourlySamples:recordedPair(1,90,2)})[0];return e.status==='estimate'&&e.elapsedDays===1&&Math.abs(e.netPoints-(90-100/7))<1e-9&&!Object.prototype.hasOwnProperty.call(e,'netUpper');})()"] toBool], @"one-day reset records only the observed 90% minus one daily reference");
    Check([[js evaluateScript:@"(()=>{const e=CWAnalysis.resetHistory({hourlySamples:recordedPair(2,90,2)})[0];return e.status==='estimate'&&e.elapsedDays===2&&Math.abs(e.netPoints-(90-2*100/7))<1e-9;})()"] toBool], @"two-day reset uses its own interval for the 90% observed balance");
    Check([[js evaluateScript:@"(()=>{const negative=CWAnalysis.resetHistory({hourlySamples:recordedPair(1,10,2)})[0],zero=CWAnalysis.resetHistory({hourlySamples:recordedPair(2,200/7,2)})[0];return negative.netPoints<0&&Math.abs(negative.netPoints-(10-100/7))<1e-9&&Math.abs(zero.netPoints)<1e-9;})()"] toBool], @"negative and zero recorded differences stay signed and precise");
    Check([[js evaluateScript:@"(()=>{const rows=[recordedQ(.1,20,0),recordedQ(1-4/24,90,0),recordedQ(1+4/24,2,1)],e=CWAnalysis.resetHistory({hourlySamples:rows})[0],sum=CWAnalysis.resetTotals({hourlySamples:rows},'2026-10-31','2026-10-31');return e.status==='unknown_gap'&&e.netPoints===null&&sum.count===1&&sum.unknownCount===1&&sum.netPoints===null;})()"] toBool], @"a long observation gap remains unknown instead of becoming zero");
    [js evaluateScript:@"var recordedBoundary={hourlySamples:[recordedQ(.1,20,0),recordedQ(1-1/1440,90,0),recordedQ(1+1/1440,2,1),recordedQ(2-1/1440,10,1),recordedQ(2+1/1440,1,2)]};"];
    Check([[js evaluateScript:@"(()=>{const week=CWAnalysis.resetTotals(recordedBoundary,'2026-10-26','2026-11-01'),oct=CWAnalysis.resetTotals(recordedBoundary,'2026-10-01','2026-10-31'),nov=CWAnalysis.resetTotals(recordedBoundary,'2026-11-01','2026-11-30');return week.count===2&&week.knownCount===2&&Math.abs(week.netPoints-(100-2*100/7))<1e-9&&oct.count===1&&Math.abs(oct.netPoints-(90-100/7))<1e-9&&nov.count===1&&Math.abs(nov.netPoints-(10-100/7))<1e-9;})()"] toBool], @"weekly and monthly totals include only events in their calendar boundaries and add positive and negative values");
    [js evaluateScript:@"var recordedMixed={hourlySamples:[...recordedPair(1,90,2,'codex'),...recordedPair(1,80,1,'other')]};"];
    Check([[js evaluateScript:@"(()=>{const sum=CWAnalysis.resetTotals(recordedMixed,'2026-10-31','2026-10-31');return sum.count===2&&sum.knownCount===2&&sum.incompatible&&sum.netPoints===null;})()"] toBool], @"different quota limits are not combined");
    [js evaluateScript:@"var recordedLegacy={legacyResetEvents:[{id:'legacy',limitId:'codex',at:recordedBase+86400,date:'2026-10-31',observedAt:recordedBase+86400+120,previousAt:recordedBase+86400-120,previousResetAt:recordedBase+604800,newResetAt:recordedBase+86400+604800,beforeUsed:90,afterUsed:2,netPoints:999999,netUpper:1000000}]};"];
    Check([[js evaluateScript:@"(()=>{const event=CWAnalysis.resetHistory(recordedLegacy)[0],sum=CWAnalysis.resetTotals(recordedLegacy,'2026-10-31','2026-10-31');return Math.abs(event.netPoints-(90-100/7))<1e-9&&!Object.prototype.hasOwnProperty.call(event,'netUpper')&&sum.count===1&&Math.abs(sum.netPoints-(90-100/7))<1e-9&&!Object.prototype.hasOwnProperty.call(sum,'lower')&&!Object.prototype.hasOwnProperty.call(sum,'upper');})()"] toBool], @"legacy netUpper and stored estimates do not affect recalculated single-value ledger totals");
    printf("Recorded reset ledger checks: %lu passed\n",(unsigned long)(passed-startCount));
}
static void RunQuotaDisplayRoundingTests(JSContext *js, NSString *projectRoot) {
    NSString *fixturePath = [projectRoot stringByAppendingPathComponent:@"Tests/fixtures/quota-unification.json"];
    NSDictionary *fixture = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:fixturePath] options:0 error:nil];
    NSString *uiPath = [projectRoot stringByAppendingPathComponent:@"Resources/analysis-ui.js"];
    NSString *source = [NSString stringWithContentsOfFile:uiPath encoding:NSUTF8StringEncoding error:nil];
    NSString *line = nil;
    for (NSString *candidate in [source componentsSeparatedByString:@"\n"]) {
        if ([candidate containsString:@"const quotaPercent = n =>"]) { line=candidate; break; }
    }
    NSString *prefix = @"  const quotaPercent = n => ";
    Check(line && [line hasPrefix:prefix] && [line hasSuffix:@";"], @"HTML quota display rounding helper is present");
    NSString *expression = [line substringWithRange:NSMakeRange(prefix.length,line.length-prefix.length-1)];
    [js evaluateScript:[NSString stringWithFormat:@"globalThis.testQuotaPercent = n => %@;",expression]];
    Check(!js.exception, @"HTML quota rounding helper evaluates in JavaScriptCore");
    for (NSDictionary *testCase in fixture[@"remainingCases"]) {
        double used = [testCase[@"used"] doubleValue];
        NSInteger jsUsed = [[[js evaluateScript:[NSString stringWithFormat:@"testQuotaPercent(%@)",testCase[@"used"]]] toNumber] integerValue];
        NSInteger nativeRemaining = [[[NSString stringWithFormat:@"%.0f%%",100-used] stringByReplacingOccurrencesOfString:@"%" withString:@""] integerValue];
        NSInteger expectedUsed = [testCase[@"expectedUsed"] integerValue], expectedRemaining = [testCase[@"expectedRemaining"] integerValue];
        Check(jsUsed==expectedUsed && 100-jsUsed==expectedRemaining && nativeRemaining==expectedRemaining,
              [NSString stringWithFormat:@"half-even used and remaining display agree for %.1f%%",used]);
    }
}
static void RunSessionQuotaImportTests(JSContext *js, NSString *scratch, NSString *projectRoot) {
    NSUInteger startCount = passed;
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *fixtureRoot = [projectRoot stringByAppendingPathComponent:@"Tests/fixtures/session-quota"];
    NSString *home = [scratch stringByAppendingPathComponent:@"synthetic-codex-home"];
    NSError *error = nil;
    BOOL copied = [files copyItemAtPath:fixtureRoot toPath:home error:&error];
    Check(copied, @"synthetic session fixture copied into an isolated CODEX_HOME");
    NSString *priorHome = NSProcessInfo.processInfo.environment[@"CODEX_HOME"];
    setenv("CODEX_HOME",home.UTF8String,1);
    NSString *account = CWAccountKey(@{@"type":@"chatgpt",@"id":@"synthetic-account-A"});
    NSArray *samples = CWReadSessionQuota(account);
    NSUInteger zeroCount=0, twelveCount=0; BOOL weeklyOnly=YES;
    for (NSDictionary *sample in samples) {
        double used=[sample[@"used"] doubleValue];
        zeroCount += used==0; twelveCount += used==12;
        weeklyOnly &= [sample[@"duration"] isEqual:@10080];
    }
    Check(samples.count==3 && zeroCount==1 && twelveCount==2 && weeklyOnly,
          @"session metadata isolates the account, accepts a true zero and week-duration secondary limit, and reads archived sessions");
    NSArray *repeat = CWReadSessionQuota(account);
    Check(repeat.count==samples.count, @"re-reading cached active and archived sessions returns the same source rows");
    NSDictionary *dataObject=@{@"today":@"2026-10-12",@"hourlySamples":@[],@"sessionQuotaSamples":samples,
        @"currentQuota":@{@"at":@1791770400,@"used":@12,@"reset":@1792371600,@"duration":@10080,@"limitId":@"codex"}};
    JSValue *analysis=[js evaluateScript:@"CWAnalysis"], *data=[JSValue valueWithObject:dataObject inContext:js];
    NSDictionary *before=[[analysis[@"cumulativeQuota"] callWithArguments:@[data,@"2026-10-12",@"2026-10-18"]] toDictionary];
    NSArray *unique=[[analysis[@"quotaReadings"] callWithArguments:@[data]] toArray];
    Check(unique.count==2 && fabs([before[@"points"] doubleValue]-12)<1e-9,
          @"duplicate active and archived samples contribute once while a recorded zero remains a baseline");

    NSString *appendFixture=[fixtureRoot stringByAppendingPathComponent:@"append-event.jsonl"];
    NSString *append=[NSString stringWithContentsOfFile:appendFixture encoding:NSUTF8StringEncoding error:&error];
    NSString *current=[home stringByAppendingPathComponent:@"sessions/current.jsonl"];
    NSFileHandle *handle=[NSFileHandle fileHandleForWritingAtPath:current]; [handle seekToEndOfFile];
    [handle writeData:[append dataUsingEncoding:NSUTF8StringEncoding]]; [handle closeFile];
    [files setAttributes:@{NSFileModificationDate:[NSDate dateWithTimeIntervalSinceNow:10]} ofItemAtPath:current error:&error];
    NSArray *updated=CWReadSessionQuota(account);
    NSDictionary *updatedDataObject=@{@"today":@"2026-10-12",@"hourlySamples":@[],@"sessionQuotaSamples":updated,
        @"currentQuota":@{@"at":@1791802800,@"used":@22,@"reset":@1792371600,@"duration":@10080,@"limitId":@"codex"}};
    JSValue *updatedData=[JSValue valueWithObject:updatedDataObject inContext:js];
    NSDictionary *after=[[analysis[@"cumulativeQuota"] callWithArguments:@[updatedData,@"2026-10-12",@"2026-10-18"]] toDictionary];
    NSArray *restarted=CWReadSessionQuota(account);
    Check(updated.count==4 && restarted.count==4 && fabs([after[@"points"] doubleValue]-22)<1e-9,
          @"appended session data invalidates the file cache without re-counting archived duplicates");
    handle=[NSFileHandle fileHandleForWritingAtPath:current]; [handle seekToEndOfFile];
    for (NSString *stamp in @[@"2026-10-12T15:59:59.987Z",@"2026-10-12T23:59:59.987+08:00",
                             @"2026-10-12T16:00:00.001Z",@"invalid"]) {
        NSString *line=[append stringByReplacingOccurrencesOfString:@"2026-10-12T03:00:00Z" withString:stamp];
        [handle writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
    }
    [handle closeFile];
    NSArray *timed=CWReadSessionQuota(account);
    NSUInteger justBefore=0,justAfter=0;
    for (NSDictionary *row in timed) {
        if (fabs([row[@"at"] doubleValue]-1791820799.987)<1e-6 && [row[@"date"] isEqual:@"2026-10-12"]) justBefore++;
        if (fabs([row[@"at"] doubleValue]-1791820800.001)<1e-6 && [row[@"date"] isEqual:@"2026-10-13"]) justAfter++;
    }
    Check(timed.count==7 && justBefore==2 && justAfter==1,@"UTC milliseconds and explicit offsets agree across local midnight and malformed timestamps are skipped");
    if (priorHome) setenv("CODEX_HOME",priorHome.UTF8String,1); else unsetenv("CODEX_HOME");
    printf("Session quota import checks: %lu passed\n",(unsigned long)(passed-startCount));
}
static void RunUsageHistoryStorageTests(NSString *scratch) {
    NSUInteger startCount = passed;
    NSError *error = nil;
    double cycleStart = Date(@"2026-10-10 12:00:00").timeIntervalSince1970;
    double oldDeadline = Date(@"2026-10-17 12:00:00").timeIntervalSince1970;
    double newDeadline = Date(@"2026-10-24 12:00:00").timeIntervalSince1970;
    double observedAt = Date(@"2026-10-20 00:05:00").timeIntervalSince1970;
    NSDictionary *oldLedger = @{@"id":@"legacy-reset", @"limitId":@"legacy-meter",
        @"at":@([Date(@"2026-10-08 12:00:00") timeIntervalSince1970]),
        @"date":@"2026-10-08", @"observedAt":@([Date(@"2026-10-08 12:01:00") timeIntervalSince1970]),
        @"previousAt":@([Date(@"2026-10-08 11:59:00") timeIntervalSince1970]),
        @"previousResetAt":@([Date(@"2026-10-15 11:59:00") timeIntervalSince1970]),
        @"newResetAt":@([Date(@"2026-10-15 12:00:00") timeIntervalSince1970]),
        @"beforeUsed":@88, @"afterUsed":@0};
    NSString *path = [scratch stringByAppendingPathComponent:@"quota-storage-history.json"];
    NSDictionary *legacyProfile = @{@"days":@{}, @"resetEvents":@{@"legacy-reset":oldLedger}};
    NSDictionary *legacyHistory = @{@"version":@1, @"accounts":@{@"a":legacyProfile}};
    NSData *historyBytes = [NSJSONSerialization dataWithJSONObject:legacyHistory options:NSJSONWritingPrettyPrinted error:&error];
    Check(historyBytes && [historyBytes writeToFile:path options:NSDataWritingAtomic error:&error], @"legacy history fixture is written to an isolated temporary file");

    NSDictionary *oldSession = @{@"at":@(oldDeadline-60), @"used":@90, @"reset":@(oldDeadline),
        @"duration":@10080, @"limitId":@"codex", @"source":@"session"};
    NSDictionary *newSession = @{@"at":@(oldDeadline), @"used":@0, @"reset":@(newDeadline),
        @"duration":@10080, @"limitId":@"codex", @"source":@"session"};
    NSMutableDictionary *sampleUsage = Usage(20,newDeadline,@"a");
    sampleUsage[@"sessionQuotaSamples"] = @[oldSession,newSession,newSession];
    UsageHistory *history = [[UsageHistory alloc] initWithPath:path];
    BOOL saved = [history recordUsage:sampleUsage at:[NSDate dateWithTimeIntervalSince1970:observedAt] error:&error];
    NSDictionary *profile = history.data[@"accounts"][@"a"];
    NSArray *events = [profile[@"resetEvents"] allValues];
    NSDictionary *sessionEvent = nil;
    for (NSDictionary *event in events) if ([event[@"limitId"] isEqual:@"codex"]) sessionEvent=event;
    BOOL migration = saved && [profile[@"quotaMathVersion"] isEqual:@2] &&
        [profile[@"legacyResetEvents"][@"legacy-reset"] isEqual:oldLedger] &&
        [profile[@"sessionQuotaSamples"] count]==2 &&
        [profile[@"quotaBaselines"][@"2026-10-20"][@"used"] isEqual:@20] &&
        [sessionEvent[@"detectedSource"] isEqual:@"session"] &&
        [sessionEvent[@"previousCycleAt"] doubleValue]==cycleStart &&
        [sessionEvent[@"status"] isEqual:@"estimate"] &&
        fabs([sessionEvent[@"elapsedDays"] doubleValue]-7)<1e-9 &&
        fabs([sessionEvent[@"costPoints"] doubleValue]-100)<1e-9;
    Check(migration, @"recordUsage migrates the legacy ledger, deduplicates sessions, saves a midnight baseline, and rebuilds the ledger through JavaScriptCore");
    BOOL frequency = ![history isRecordDueAt:[NSDate dateWithTimeIntervalSince1970:observedAt+3599] account:@"a"] &&
        [history isRecordDueAt:[NSDate dateWithTimeIntervalSince1970:observedAt+3600] account:@"a"];
    NSMutableDictionary *observedUsage = Usage(21,newDeadline,@"a");
    observedUsage[@"sessionQuotaSamples"] = @[oldSession,newSession,newSession];
    [history observeUsage:observedUsage at:[NSDate dateWithTimeIntervalSince1970:observedAt+3600] error:&error];
    history = [[UsageHistory alloc] initWithPath:path];
    profile = history.data[@"accounts"][@"a"];
    Check(frequency && [profile[@"legacyResetEvents"][@"legacy-reset"] isEqual:oldLedger] &&
        [profile[@"sessionQuotaSamples"] count]==2 && [profile[@"quotaBaselines"][@"2026-10-20"][@"used"] isEqual:@20] &&
        [profile[@"hourlySamples"] count]==1 && [profile[@"quotaObservation"][@"used"] isEqual:@21],
        @"observeUsage round-trips quota state without changing the hourly baseline or duplicating imported rows");

    NSString *blocker = [scratch stringByAppendingPathComponent:@"quota-storage-blocker"];
    [@"file" writeToFile:blocker atomically:YES encoding:NSUTF8StringEncoding error:nil];
    UsageHistory *failed = [[UsageHistory alloc] initWithPath:[blocker stringByAppendingPathComponent:@"history.json"]];
    BOOL failureResult = [failed recordUsage:sampleUsage at:[NSDate dateWithTimeIntervalSince1970:observedAt] error:&error];
    Check(!failureResult && !failed.data[@"accounts"][@"a"] &&
        [failed isRecordDueAt:[NSDate dateWithTimeIntervalSince1970:observedAt] account:@"a"],
        @"failed atomic persistence leaves the in-memory hourly baseline untouched");

    UsageHistory *rolling = [[UsageHistory alloc] initWithPath:[scratch stringByAppendingPathComponent:@"quota-zero-rollover.json"]];
    double beforeAt=Date(@"2026-10-12 23:55:00").timeIntervalSince1970;
    double afterAt=Date(@"2026-10-13 00:05:00").timeIntervalSince1970;
    double nowAt=Date(@"2026-10-13 01:05:00").timeIntervalSince1970;
    long beforeReset=Date(@"2026-10-19 23:55:00").timeIntervalSince1970;
    long afterReset=Date(@"2026-10-20 00:05:00").timeIntervalSince1970;
    [rolling recordUsage:Usage(0,beforeReset,@"a") at:[NSDate dateWithTimeIntervalSince1970:beforeAt] error:nil];
    [rolling observeUsage:Usage(0,afterReset,@"a") at:[NSDate dateWithTimeIntervalSince1970:afterAt] error:nil];
    [rolling observeUsage:Usage(0,afterReset,@"a") at:[NSDate dateWithTimeIntervalSince1970:nowAt] error:nil];
    NSDictionary *rollingProfile=rolling.data[@"accounts"][@"a"];
    NSDictionary *rollingQuota=rollingProfile[@"quotaObservation"];
    NSDictionary *rollingStatus=CWDailyQuotaStatus(rollingProfile,rollingQuota,[NSDate dateWithTimeIntervalSince1970:nowAt]);
    NSDictionary *rollingData=@{@"days":[rollingProfile[@"days"] allValues] ?: @[],@"hourlySamples":[rollingProfile[@"hourlySamples"] allValues] ?: @[],
        @"sessionQuotaSamples":[rollingProfile[@"sessionQuotaSamples"] allValues] ?: @[],@"quotaBaselines":[rollingProfile[@"quotaBaselines"] allValues] ?: @[],
        @"recentQuotaSamples":rollingProfile[@"recentQuotaSamples"] ?: @[],@"resetEvents":[rollingProfile[@"resetEvents"] allValues] ?: @[],
        @"legacyResetEvents":[rollingProfile[@"legacyResetEvents"] allValues] ?: @[],@"currentQuota":rollingQuota ?: NSNull.null,@"today":@"2026-10-13"};
    Check([rollingStatus[@"kind"] isEqual:@"estimated"] && [rollingStatus[@"value"] isEqual:@0] &&
        [rollingStatus[@"label"] containsString:@"约"] && [rollingProfile[@"resetEvents"] count]==0 && [rollingData[@"hourlySamples"] count]==1,
        @"Native daily status keeps an empty cycle across midnight schedule rollover without reporting reset-today");
    printf("UsageHistory storage checks: %lu passed\n",(unsigned long)(passed-startCount));
}
static NSDictionary *FrozenQuotaSummary(NSDictionary *data, JSContext *js) {
    JSValue *analysis=[js evaluateScript:@"CWAnalysis"];
    JSValue *input=[JSValue valueWithObject:data inContext:js];
    NSArray *readings=[[analysis[@"quotaReadings"] callWithArguments:@[input]] toArray];
    NSArray *cycles=[[analysis[@"quotaCycles"] callWithArguments:@[input]] toArray];
    NSArray *resets=[[analysis[@"resetHistory"] callWithArguments:@[input]] toArray];
    NSString *today=data[@"today"];
    NSDateFormatter *formatter=[NSDateFormatter new]; formatter.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; formatter.dateFormat=@"yyyy-MM-dd";
    NSDate *todayDate=[formatter dateFromString:today];
    NSString *monthStart=[[today substringToIndex:7] stringByAppendingString:@"-01"];
    NSInteger weekday=[NSCalendar.currentCalendar component:NSCalendarUnitWeekday fromDate:todayDate];
    NSInteger daysSinceMonday=(weekday+5)%7;
    NSString *weekStart=[formatter stringFromDate:[todayDate dateByAddingTimeInterval:-daysSinceMonday*86400]];
    NSDictionary *week=[[analysis[@"cumulativeExcess"] callWithArguments:@[input,weekStart,today]] toDictionary];
    NSDictionary *month=[[analysis[@"cumulativeExcess"] callWithArguments:@[input,monthStart,today]] toDictionary];
    NSDictionary *daily=[[analysis[@"dailyQuotaStatus"] callWithArguments:@[input,data[@"currentQuota"] ?: @{},today]] toDictionary];
    NSMutableArray *cyclePeaks=[NSMutableArray array],*cycleStarts=[NSMutableArray array];
    for (NSDictionary *cycle in cycles) { [cyclePeaks addObject:cycle[@"peak"] ?: NSNull.null]; [cycleStarts addObject:cycle[@"start"] ?: NSNull.null]; }
    double resetNet=0; NSUInteger knownResets=0,unknownResets=0;
    for (NSDictionary *event in resets) { if ([event[@"netPoints"] isKindOfClass:NSNumber.class]) { resetNet += [event[@"netPoints"] doubleValue]; knownResets++; } else unknownResets++; }
    NSDictionary *current=data[@"currentQuota"];
    return @{@"currentAt":current[@"at"] ?: NSNull.null,@"currentUsed":current[@"used"] ?: NSNull.null,
      @"readings":@(readings.count),@"sessionQuotaSamples":@([data[@"sessionQuotaSamples"] count]),@"cycles":@(cycles.count),@"cyclePeaks":cyclePeaks,@"cycleStarts":cycleStarts,
      @"week":@{@"points":week[@"points"] ?: NSNull.null,@"referenceDays":week[@"referenceDays"] ?: NSNull.null,@"referencePoints":week[@"referencePoints"] ?: NSNull.null,@"netPoints":week[@"netPoints"] ?: NSNull.null},
      @"month":@{@"points":month[@"points"] ?: NSNull.null,@"referenceDays":month[@"referenceDays"] ?: NSNull.null,@"referencePoints":month[@"referencePoints"] ?: NSNull.null,@"netPoints":month[@"netPoints"] ?: NSNull.null},
      @"daily":@{@"kind":daily[@"kind"] ?: NSNull.null,@"value":daily[@"value"] ?: NSNull.null,@"label":daily[@"label"] ?: NSNull.null},
      @"resetHistory":@{@"count":@(resets.count),@"knownCount":@(knownResets),@"unknownCount":@(unknownResets),@"netPoints":@(resetNet)},
      @"storedResetEvents":@([data[@"resetEvents"] count])};
}
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        setenv("TZ","Asia/Shanghai",1); tzset();
        NSString *root = [NSString stringWithUTF8String:argv[1]], *mock = [NSString stringWithUTF8String:argv[2]];
        if (argc > 3 && !strcmp(argv[3],"--quota-storage")) {
            RunUsageHistoryStorageTests(root);
            NSString *projectRoot = [[NSString stringWithUTF8String:__FILE__] stringByDeletingLastPathComponent].stringByDeletingLastPathComponent;
            Check(CWRunHistoryPerformanceTests(root,projectRoot), @"history transaction, batch and card regressions");
            printf("Quota storage checks: %lu passed\n",(unsigned long)passed);
            return 0;
        }
        if (argc > 3 && !strcmp(argv[3],"--quota-core")) {
            NSString *projectRoot = [[NSString stringWithUTF8String:__FILE__] stringByDeletingLastPathComponent].stringByDeletingLastPathComponent;
            NSString *analysisResources = [projectRoot stringByAppendingPathComponent:@"Resources"];
            JSContext *js = [JSContext new];
            [js evaluateScript:[NSString stringWithContentsOfFile:[analysisResources stringByAppendingPathComponent:@"analysis-data.js"] encoding:NSUTF8StringEncoding error:nil]];
            Check(!js.exception, @"analysis JavaScript parses with system JavaScriptCore");
            RunQuotaUnificationTests(js,projectRoot);
            RunRecordedResetLedgerTests(js);
            RunQuotaDisplayRoundingTests(js,projectRoot);
            RunSessionQuotaImportTests(js,root,projectRoot);
            printf("Quota core checks: %lu passed\n",(unsigned long)passed);
            return 0;
        }
        if (argc > 4 && !strcmp(argv[3],"--quota-frozen")) {
            NSString *reportPath=[NSString stringWithUTF8String:argv[4]];
            NSString *html=[NSString stringWithContentsOfFile:reportPath encoding:NSUTF8StringEncoding error:nil];
            NSString *marker=@"<script type=\"application/json\" id=\"usage-data\">";
            NSRange start=[html rangeOfString:marker];
            NSRange end=start.location==NSNotFound ? NSMakeRange(NSNotFound,0) : [html rangeOfString:@"</script>" options:0 range:NSMakeRange(NSMaxRange(start),html.length-NSMaxRange(start))];
            if (!html || start.location==NSNotFound || end.location==NSNotFound) return 2;
            NSString *payloadText=[html substringWithRange:NSMakeRange(NSMaxRange(start),end.location-NSMaxRange(start))];
            NSDictionary *payload=[NSJSONSerialization JSONObjectWithData:[payloadText dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            NSString *projectRoot=[[NSString stringWithUTF8String:__FILE__] stringByDeletingLastPathComponent].stringByDeletingLastPathComponent;
            NSString *analysisPath=[projectRoot stringByAppendingPathComponent:@"Resources/analysis-data.js"];
            JSContext *js=[JSContext new]; [js evaluateScript:[NSString stringWithContentsOfFile:analysisPath encoding:NSUTF8StringEncoding error:nil]];
            if (![payload isKindOfClass:NSDictionary.class] || js.exception) return 3;
            NSDictionary *summary=FrozenQuotaSummary(payload,js);
            NSData *summaryBytes=[NSJSONSerialization dataWithJSONObject:summary options:NSJSONWritingPrettyPrinted error:nil];
            fwrite(summaryBytes.bytes,1,summaryBytes.length,stdout); fputc('\n',stdout);
            return 0;
        }
        if (argc > 3 && !strcmp(argv[3],"--live")) {
            NSError *error; NSDictionary *usage = [[CodexUsageReader new] readUsage:&error];
            if (!usage) { fprintf(stderr,"%s\n",error.localizedDescription.UTF8String); return 1; }
            printf("Live quota used: %.0f%%; account identified: %s; token rows: %lu; token error: %s\n",[usage[@"long"][@"usedPercent"] doubleValue],usage[@"accountKey"] ? "yes" : "no",(unsigned long)[usage[@"tokens"][@"dailyUsageBuckets"] count],[usage[@"tokenError"] ?: @"none" UTF8String]);
            return usage[@"accountKey"] ? 0 : 1;
        }
        NSError *error = nil;
        NSDictionary *limits = @{@"rateLimitsByLimitId":@{@"other":@{@"primary":@{@"usedPercent":@42,@"windowDurationMins":@10080},@"secondary":@{@"usedPercent":@17,@"windowDurationMins":@300}}}};
        NSDictionary *parsed = CWParseLimits(limits,&error);
        Check([parsed[@"long"][@"usedPercent"] isEqual:@42] && [parsed[@"short"][@"windowDurationMins"] isEqual:@300],@"non-codex bucket and swapped windows");
        Check(!CWParseLimits(@{@"rateLimits":@{@"primary":@{@"usedPercent":NSNull.null}}},&error),@"missing quota is not zero");
        NSDictionary *validBucket = @{@"primary":@{@"usedPercent":@0,@"windowDurationMins":@10080}};
        NSDictionary *badBucket = @{@"primary":@{@"usedPercent":@NO,@"windowDurationMins":@20160}};
        parsed = CWParseLimits(@{@"rateLimitsByLimitId":@{@"codex":@{}},@"rateLimits":validBucket},nil);
        Check([parsed[@"long"][@"usedPercent"] isEqual:@0],@"empty codex bucket falls back to valid legacy quota");
        parsed = CWParseLimits(@{@"rateLimitsByLimitId":@{@"codex":badBucket,@"valid":validBucket}},nil);
        Check([parsed[@"limitId"] isEqual:@"valid"],@"boolean quota is not a numeric reading");
        parsed = CWParseLimits(@{@"rateLimits":@{@"primary":@{@"usedPercent":@120,@"windowDurationMins":@10080}}},nil);
        Check([parsed[@"long"][@"usedPercent"] isEqual:@100] && !parsed[@"short"],@"clamp quota and hide absent short window");
        Check([CWResetText(@(Date(@"2026-10-20 00:00:00").timeIntervalSince1970),Date(@"2026-10-13 00:00:01")) containsString:@"6天23小时59分"],@"reset countdown floors rather than rounds up");
        Check([CWResetText(NSNull.null,NSDate.date) isEqual:@"重置时间未知"],@"unknown reset time");
        Check(CWAccountKey(@{@"type":@"chatgpt",@"id":@"fixture"}).length == 64 && !CWAccountKey(@{@"type":@"apikey"}),@"account isolation without credentials");
        UsageHistory *h = [[UsageHistory alloc] initWithPath:[root stringByAppendingPathComponent:@"history.json"]];
        double ledgerStart=Date(@"2026-10-13 10:00:00").timeIntervalSince1970;
        UsageHistory *ledger=[[UsageHistory alloc] initWithPath:[root stringByAppendingPathComponent:@"reset-ledger.json"]];
        [ledger recordUsage:Usage(90,ledgerStart+604800,@"a") at:[NSDate dateWithTimeIntervalSince1970:ledgerStart+86400-60] error:nil];
        [ledger observeUsage:Usage(0,ledgerStart+86400+604800,@"a") at:[NSDate dateWithTimeIntervalSince1970:ledgerStart+86400+60] error:nil];
        NSDictionary *event=[ledger.data[@"accounts"][@"a"][@"resetEvents"] allValues].firstObject;
        Check(fabs([event[@"netPoints"] doubleValue]-(90-100.0/7))<1e-9 && [event[@"elapsedDays"] isEqual:@1] && !event[@"netUpper"],@"one-day reset records only the observed daily-reference difference");
        [ledger observeUsage:Usage(1,ledgerStart+86400+604800,@"a") at:[NSDate dateWithTimeIntervalSince1970:ledgerStart+86400+120] error:nil];
        ledger=[[UsageHistory alloc] initWithPath:ledger.path];
        event=[ledger.data[@"accounts"][@"a"][@"resetEvents"] allValues].firstObject;
        Check([ledger.data[@"accounts"][@"a"][@"resetEvents"] count]==1 && [ledger.data[@"accounts"][@"a"][@"hourlySamples"] count]==1 &&
            [event[@"beforeUsed"] isEqual:@90] && [event[@"afterUsed"] isEqual:@0] &&
            [event[@"at"] doubleValue]==ledgerStart+86400 && [event[@"observedAt"] doubleValue]==ledgerStart+86400+60 &&
            [event[@"previousAt"] doubleValue]==ledgerStart+86400-60 && [event[@"previousResetAt"] doubleValue]==ledgerStart+604800 &&
            [event[@"newResetAt"] doubleValue]==ledgerStart+86400+604800 && fabs([event[@"netPoints"] doubleValue]-(90-100.0/7))<1e-9 && !event[@"netUpper"],
            @"reset balance, used readings, and timestamp evidence survive native storage reload");
        [ledger observeUsage:Usage(90,ledgerStart+86400+604800,@"a") at:[NSDate dateWithTimeIntervalSince1970:ledgerStart+3*86400-60] error:nil];
        [ledger observeUsage:Usage(0,ledgerStart+3*86400+604800,@"a") at:[NSDate dateWithTimeIntervalSince1970:ledgerStart+3*86400+60] error:nil];
        event=ledger.data[@"accounts"][@"a"][@"resetEvents"][[NSString stringWithFormat:@"codex:%.0f",ledgerStart+3*86400+60]];
        Check(fabs([event[@"netPoints"] doubleValue]-(90-2*100.0/7))<1e-9 && [event[@"elapsedDays"] isEqual:@2],@"the next reset uses its own two-day interval and does not reuse the earlier cycle");
        [ledger observeUsage:Usage(30,ledgerStart+3*86400+604800,@"a") at:[NSDate dateWithTimeIntervalSince1970:ledgerStart+3*86400+3600] error:nil];
        [ledger observeUsage:Usage(0,ledgerStart+4*86400+604800,@"a") at:[NSDate dateWithTimeIntervalSince1970:ledgerStart+4*86400+60] error:nil];
        event=ledger.data[@"accounts"][@"a"][@"resetEvents"][[NSString stringWithFormat:@"codex:%.0f",ledgerStart+4*86400+60]];
        Check([event[@"netPoints"] isEqual:NSNull.null] && [event[@"status"] isEqual:@"unknown_gap"],@"a reset after an observation gap is retained without invented gain");
        [ledger observeUsage:Usage(40,ledgerStart+4*86400+604801,@"a") at:[NSDate dateWithTimeIntervalSince1970:ledgerStart+4*86400+120] error:nil];
        Check([ledger.data[@"accounts"][@"a"][@"resetEvents"] count]==3,@"a reset date correction does not create another ledger event");
        UsageHistory *scheduled=[[UsageHistory alloc] initWithPath:[root stringByAppendingPathComponent:@"scheduled-ledger.json"]];
        [scheduled observeUsage:Usage(90,ledgerStart+604800,@"a") at:[NSDate dateWithTimeIntervalSince1970:ledgerStart+604800-60] error:nil];
        [scheduled observeUsage:Usage(0,ledgerStart+2*604800,@"a") at:[NSDate dateWithTimeIntervalSince1970:ledgerStart+604800+60] error:nil];
        event=[scheduled.data[@"accounts"][@"a"][@"resetEvents"] allValues].firstObject;
        Check([event[@"kind"] isEqual:@"scheduled"] && fabs([event[@"netPoints"] doubleValue]+10)<0.001,@"scheduled resets also record the personal daily-reference balance");
        long resetA = Date(@"2026-10-19 12:00:00").timeIntervalSince1970;
        long resetB = Date(@"2026-10-20 12:30:00").timeIntervalSince1970;
        Check([h recordUsage:Usage(20,resetA,@"a") at:Date(@"2026-10-13 10:00:00") error:&error] && [[h rowsForAccount:@"a"].firstObject[@"observedQuotaPoints"] isEqual:@0],@"first sample is baseline, not all previous consumption");
        Check(![h isRecordDueAt:Date(@"2026-10-13 10:59:59") account:@"a"] && [h isRecordDueAt:Date(@"2026-10-13 11:00:00") account:@"a"],@"save is due only after one full hour");
        UsageHistory *restarted = [[UsageHistory alloc] initWithPath:h.path];
        Check(![restarted isRecordDueAt:Date(@"2026-10-13 10:10:00") account:@"a"] && [restarted isRecordDueAt:Date(@"2026-10-13 10:10:00") account:@"new-account"],@"hourly save guard survives restart and stays account-specific");
        NSMutableDictionary *withShort = Usage(24,resetA,@"a");
        withShort[@"short"] = @{@"usedPercent":@12,@"windowDurationMins":@300};
        [h recordUsage:withShort at:Date(@"2026-10-13 11:00:00") error:nil];
        [h recordUsage:Usage(24,resetA,@"a") at:Date(@"2026-10-13 12:00:00") error:nil];
        Check(![h rowsForAccount:@"a"].firstObject[@"shortUsedPercent"] &&
              [[[h.data[@"accounts"][@"a"][@"hourlySamples"] allValues] valueForKey:@"shortUsedPercent"] containsObject:@12],
              @"expired short window does not leak into the latest summary or erase its hourly sample");
        Check([[h rowsForAccount:@"a"].firstObject[@"observedQuotaPoints"] isEqual:@4],@"increments only and duplicate refresh does not double count");
        [h recordUsage:Usage(2,resetB,@"a") at:Date(@"2026-10-13 13:00:00") error:nil];
        Check([[h rowsForAccount:@"a"].firstObject[@"observedQuotaPoints"] isEqual:@6] && [[h rowsForAccount:@"a"].firstObject[@"partial"] boolValue] && [h.data[@"accounts"][@"a"][@"resetEvents"] count]==1,@"reset starts a new segment and marks partial record");
        [h recordUsage:Usage(3,resetB+1,@"a") at:Date(@"2026-10-13 14:00:00") error:nil];
        Check([[h rowsForAccount:@"a"].firstObject[@"observedQuotaPoints"] isEqual:@7] && [h.data[@"accounts"][@"a"][@"resetEvents"] count]==1,@"schedule correction keeps same-cycle growth without another reset");
        [h recordUsage:Usage(8,resetB+1,@"a") at:Date(@"2026-10-13 16:00:00") error:nil];
        Check([CWCollectionStatus(h.data[@"accounts"][@"a"],Date(@"2026-10-13 18:00:00")) containsString:@"距保存 120 分钟"],@"offline gap is identified");
        [h recordUsage:Usage(15,resetB+1,@"a") at:Date(@"2026-10-14 00:01:00") error:nil];
        Check([[h rowsForAccount:@"a"].firstObject[@"observedQuotaPoints"] isEqual:@0],@"cross-midnight growth is not misattributed");
        [h recordUsage:Usage(40,resetA,@"b") at:Date(@"2026-10-14 01:00:00") error:nil];
        Check([h rowsForAccount:@"b"].count == 1 && [h rowsForAccount:@"a"].count == 2,@"different accounts retain separate history");
        h = [[UsageHistory alloc] initWithPath:h.path]; [h recordUsage:Usage(18,resetB+1,@"a") at:Date(@"2026-10-14 01:01:00") error:nil];
        Check([[h rowsForAccount:@"a"].firstObject[@"observedQuotaPoints"] isEqual:@3],@"sampling baseline survives restart");
        NSMutableDictionary *tokenUsage = Usage(18,resetB+1,@"a"); tokenUsage[@"tokens"] = @{@"summary":@{@"lifetimeTokens":@100000},@"dailyUsageBuckets":@[@{@"startDate":@"2026-10-12",@"tokens":@12345},@{@"startDate":@"2026-10-11",@"tokens":@0},@{@"startDate":@"bad",@"tokens":@99}]};
        [h recordUsage:tokenUsage at:Date(@"2026-10-14 02:01:00") error:nil];
        NSArray *rows = [h rowsForAccount:@"a"];
        Check(rows.count == 4 && !rows.firstObject[@"tokens"] && [rows.lastObject[@"tokens"] isEqual:@0],@"token backfill keeps server dates, null differs from true zero");
        [h recordUsage:Usage(19,resetB+1,@"a") at:Date(@"2026-10-14 03:01:00") error:nil];
        Check([h rowsForAccount:@"a"].count == 4 && [h.data[@"accounts"][@"a"][@"tokenSummary"][@"lifetimeTokens"] isEqual:@100000],@"token failure does not erase historical tokens or summary");
        NSMutableDictionary *nullSummary = Usage(19,resetB+1,@"a"); nullSummary[@"tokens"] = @{@"summary":@{@"lifetimeTokens":NSNull.null},@"dailyUsageBuckets":@[]}; [h recordUsage:nullSummary at:Date(@"2026-10-14 04:01:00") error:nil];
        Check([h.data[@"accounts"][@"a"][@"tokenSummary"][@"lifetimeTokens"] isEqual:@100000],@"nullable token metric preserves last available summary");
        Check([[h CSVForAccount:@"a"] containsString:@"2026-10-12,,,,,12345"],@"CSV exports unknown quota as empty and preserves token count");
        NSMutableDictionary *changed = Usage(20,resetB+1,@"a"); changed[@"limitId"] = @"new-bucket"; [h recordUsage:changed at:Date(@"2026-10-14 05:01:00") error:nil];
        Check(![h rowsForAccount:@"a"].firstObject[@"observedQuotaPoints"],@"incomparable quota buckets do not mix percentages");
        UsageHistory *daily = [[UsageHistory alloc] initWithPath:[root stringByAppendingPathComponent:@"daily-activity.json"]];
        NSMutableDictionary *firstDay = Usage(10,201,@"a"); firstDay[@"activity"] = @{@"threads":@[@{@"id":@"t1",@"title":@"第一天修复",@"project":@"项目",@"cwd":@"/project",@"updatedDay":@"2026-10-13",@"updatedAt":@(Date(@"2026-10-13 10:00:00").timeIntervalSince1970)}]};
        [daily recordUsage:firstDay at:Date(@"2026-10-13 10:00:00") error:nil];
        NSMutableDictionary *secondDay = Usage(20,201,@"a"); secondDay[@"activity"] = @{@"threads":@[@{@"id":@"t1",@"title":@"第二天完善",@"project":@"项目",@"cwd":@"/project",@"updatedDay":@"2026-10-14",@"updatedAt":@(Date(@"2026-10-14 10:00:00").timeIntervalSince1970)}]};
        [daily recordUsage:secondDay at:Date(@"2026-10-14 10:00:00") error:nil]; daily = [[UsageHistory alloc] initWithPath:daily.path];
        NSDictionary *activityDays = daily.data[@"accounts"][@"a"][@"activityDays"];
        Check([activityDays[@"2026-10-13"][@"t1"][@"title"] isEqual:@"第一天修复"] && [activityDays[@"2026-10-14"][@"t1"][@"title"] isEqual:@"第二天完善"] && ![activityDays[@"2026-10-13"][@"t1"][@"inferred"] boolValue],@"daily task observations survive next-day rename and restart");
        NSDictionary *profile = h.data[@"accounts"][@"a"];
        Check([CWCollectionStatus(profile,Date(@"2026-10-14 07:00:00")) containsString:@"距保存"] && ![CWCollectionStatus(profile,Date(@"2026-10-14 07:00:00")) containsString:@"Token"],@"panel collection status retains save age without token-through placeholder");
        NSString *bad = [root stringByAppendingPathComponent:@"broken.json"]; [@"not JSON" writeToFile:bad atomically:YES encoding:NSUTF8StringEncoding error:nil];
        UsageHistory *broken = [[UsageHistory alloc] initWithPath:bad]; Check(![broken recordUsage:Usage(1,10,@"x") at:NSDate.date error:&error] && [[NSString stringWithContentsOfFile:bad encoding:NSUTF8StringEncoding error:nil] isEqual:@"not JSON"],@"corrupt history stays untouched");
        NSString *nested = [root stringByAppendingPathComponent:@"invalid-structure.json"]; [@"{\"version\":1,\"accounts\":{\"a\":{\"days\":[]}}}" writeToFile:nested atomically:YES encoding:NSUTF8StringEncoding error:nil];
        UsageHistory *invalid = [[UsageHistory alloc] initWithPath:nested]; Check(![invalid recordUsage:Usage(1,10,@"a") at:NSDate.date error:&error] && [invalid rowsForAccount:@"a"].count == 0,@"invalid nested history structure is rejected safely");
        for (NSDictionary *field in @[@{@"sessionQuotaSamples":@[]},@{@"quotaBaselines":@{@"2026-10-13":@{}}},
                                       @{@"recentQuotaSamples":@{}},@{@"hourlySamples":@{@"1":NSNull.null}},@{@"legacyResetEvents":@[]}]) {
            NSMutableDictionary *damaged = [field mutableCopy]; damaged[@"days"] = @{};
            NSData *original = [NSJSONSerialization dataWithJSONObject:@{@"version":@1,@"accounts":@{@"a":damaged}} options:0 error:nil];
            [original writeToFile:nested atomically:YES];
            UsageHistory *blocked = [[UsageHistory alloc] initWithPath:nested];
            Check(!blocked.data[@"accounts"][@"a"] &&
                  ![blocked recordUsage:Usage(1,10,@"a") at:NSDate.date error:&error] &&
                  ![blocked observeUsage:Usage(1,10,@"a") at:NSDate.date error:&error] &&
                  [original isEqual:[NSData dataWithContentsOfFile:nested]],
                  [NSString stringWithFormat:@"invalid %@ blocks both history writes",field.allKeys.firstObject]);
        }
        NSString *block = [root stringByAppendingPathComponent:@"blocked"]; [@"file" writeToFile:block atomically:YES encoding:NSUTF8StringEncoding error:nil]; UsageHistory *failed = [[UsageHistory alloc] initWithPath:[block stringByAppendingPathComponent:@"history.json"]];
        Check(![failed recordUsage:Usage(1,10,@"x") at:NSDate.date error:&error] && [failed rowsForAccount:@"x"].count == 0,@"failed atomic write does not advance in-memory baseline");
        Check(![failed observeUsage:Usage(1,10,@"x") at:NSDate.date error:&error] && !failed.data[@"accounts"][@"x"],@"failed reset-observation write leaves memory unchanged");
        setenv("CODEX_HOME",root.fileSystemRepresentation,1);
        NSDictionary *rpc = Read(mock,@"normal",&error);
        Check([rpc[@"long"][@"usedPercent"] isEqual:@42] && rpc[@"short"] && [rpc[@"tokens"][@"dailyUsageBuckets"] count] == 1,@"native CLI handshake, stdout framing, both quotas and tokens");
        setenv("CW_MOCK_MODE","normal",1); CodexUsageReader *activityReader = [CodexUsageReader new]; activityReader.cliPath = mock; activityReader.includeActivity = YES;
        NSDictionary *activityUsage = [activityReader readUsage:nil];
        Check([activityUsage[@"activity"][@"threads"] count] == 2 && !activityUsage[@"activity"][@"threads"][0][@"preview"],@"local activity includes archived titles without copying prompt content");
        for (NSString *mode in @[@"activity-limit-exact",@"activity-limit-overflow"]) {
            setenv("CW_MOCK_MODE",mode.UTF8String,1);
            NSDictionary *activity=[activityReader readUsage:nil][@"activity"];
            Check([activity[@"threads"] count]==1000 && [activity[@"threads"][999][@"archived"] boolValue] &&
                  [activity[@"truncated"] boolValue]==[mode hasSuffix:@"overflow"],
                  [NSString stringWithFormat:@"activity cap across archived pages: %@",mode]);
        }
        setenv("CW_MOCK_MODE","thread-error",1); activityReader = [CodexUsageReader new]; activityReader.cliPath = mock; activityReader.includeActivity = YES;
        NSDictionary *activityFailure = [activityReader readUsage:nil];
        Check(activityFailure[@"long"] && activityFailure[@"tokens"] && activityFailure[@"activityError"],@"task listing failure does not block quota or tokens");
        Check(Read(mock,@"token-error",&error)[@"tokenError"] != nil,@"unsupported token API leaves quota working");
        Check([Read(mock,@"null-tokens",&error)[@"tokens"][@"summary"] count] == 0,@"nullable token response is safe for UI");
        Check(!Read(mock,@"init-error",&error) && [error.localizedDescription containsString:@"fixture initialize rejected"],@"JSON-RPC errors retain actionable message");
        Check(!Read(mock,@"limits-error",&error),@"quota errors propagate");
        Check(!Read(mock,@"exit",&error),@"early CLI exit returns promptly");
        Check(!Read(mock,@"switch",&error) && [error.localizedDescription containsString:@"账户发生变化"],@"account change during refresh discards mixed result");
        Check(Read(mock,@"retry",&error)[@"accountKey"] != nil,@"transient service error retries once");
        Check(Read(mock,@"legacy",&error)[@"accountKey"] != nil,@"older CLI uses account/read with required params");
        NSDictionary *unverified = Read(mock,@"check-error",&error);
        Check(unverified[@"long"] && unverified[@"accountKey"] && !unverified[@"tokens"] && unverified[@"tokenError"],@"verification failure preserves identified quota and skips uncertain tokens");
        setenv("CW_MOCK_MODE","hang",1); CodexUsageReader *cancelled = [CodexUsageReader new]; cancelled.cliPath = mock; dispatch_semaphore_t done = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY,0),^{ [cancelled readUsage:nil]; dispatch_semaphore_signal(done); }); [NSThread sleepForTimeInterval:0.15]; [cancelled cancel];
        Check(dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,3*NSEC_PER_SEC)) == 0,@"quit cancels hanging CLI without waiting for request timeout");
        [NSApplication sharedApplication]; [NSApp finishLaunching];
        NSString *analysisResources = [[[NSString stringWithUTF8String:__FILE__] stringByDeletingLastPathComponent].stringByDeletingLastPathComponent stringByAppendingPathComponent:@"Resources"];
        JSContext *js = [JSContext new]; [js evaluateScript:[NSString stringWithContentsOfFile:[analysisResources stringByAppendingPathComponent:@"analysis-data.js"] encoding:NSUTF8StringEncoding error:nil]];
        Check(!js.exception,@"analysis JavaScript parses with system JavaScriptCore");
        RunCumulativeRegressionTests(js);
        NSString *projectRoot = [[NSString stringWithUTF8String:__FILE__] stringByDeletingLastPathComponent].stringByDeletingLastPathComponent;
        RunQuotaUnificationTests(js,projectRoot);
        RunRecordedResetLedgerTests(js);
        RunQuotaDisplayRoundingTests(js,projectRoot);
        RunSessionQuotaImportTests(js,root,projectRoot);
        AppDelegate *app = [AppDelegate new]; [app buildWindow]; app.history = h; app.usage = Usage(10,NSDate.date.timeIntervalSince1970+604800,@"a"); app.lastRefresh = NSDate.date;
        [app updateUI]; Check(app.shortLabel.hidden && [app.percentLabel.stringValue isEqual:@"90%"],@"detail UI uses remaining quota and hides missing short window");
        Check([app.usedLabel.stringValue containsString:@"多用 10.00%"] && [app.titleLabel.stringValue containsString:@"当前剩余"],@"primary right metric shows the hypothetical reset benefit");
        NSDictionary *regularUsage=app.usage;
        app.usage=Usage(0,ceil(app.lastRefresh.timeIntervalSince1970)+604799,@"a"); [app updateUI];
        Check([app.usedLabel.stringValue isEqual:@"基本持平"],@"differences below display precision do not show a signed zero on the card");
        app.usage=regularUsage; [app updateUI];
        Check(app.window.styleMask == NSWindowStyleMaskBorderless && [app.window.contentView isKindOfClass:ArchiveCardView.class],@"desktop card has no title bar and routes background interaction");
        CGFloat compactHeight=app.window.contentView.frame.size.height;
        ArchiveCardView *card=(ArchiveCardView *)app.window.contentView; NSPoint original=app.window.frame.origin;
        [card mouseDown:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:NSMakePoint(30,30) modifierFlags:0 timestamp:0 windowNumber:app.window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1]];
        [card mouseDragged:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDragged location:NSMakePoint(50,50) modifierFlags:0 timestamp:0 windowNumber:app.window.windowNumber context:nil eventNumber:1 clickCount:1 pressure:1]];
        Check([card acceptsFirstMouse:nil] && NSEqualPoints(app.window.frame.origin,NSMakePoint(original.x+20,original.y+20)),@"card dragging moves the window and accepts the first mouse gesture");
        NSMenu *menu=[app cardMenu];
        Check([menu itemWithTitle:@"用量分析"] && [menu itemWithTitle:@"每日历史"] && [menu itemWithTitle:@"设置"].submenu.numberOfItems==5,@"right-click menu retains analysis, history and existing settings");
        Check(![menu itemWithTitle:@"趣味"] && ![menu itemWithTitle:@"显示详情"],@"card has one analysis entry without duplicate details actions");
        id savedTheme=[NSUserDefaults.standardUserDefaults objectForKey:@"cardTheme"];
        BOOL themesWork=YES;
        for (NSString *theme in ThemeKeys()) {
            NSMenuItem *item=[NSMenuItem new]; item.representedObject=theme; [app changeTheme:item];
            AppDelegate *reopened=[AppDelegate new]; [reopened buildWindow];
            NSArray *choices=[[app cardMenu] itemWithTitle:@"主题"].submenu.itemArray;
            NSUInteger selected=0; for(NSMenuItem *choice in choices) selected+=choice.state==NSControlStateValueOn;
            themesWork &= [reopened.theme isEqual:theme] && choices.count==3 && selected==1 && [app.percentLabel.stringValue isEqual:@"90%"];
        }
        if(savedTheme) [NSUserDefaults.standardUserDefaults setObject:savedTheme forKey:@"cardTheme"]; else [NSUserDefaults.standardUserDefaults removeObjectForKey:@"cardTheme"];
        app.theme=@"storm"; [app applyTheme]; [app updateUI];
        Check(themesWork,@"all three theme selections persist and preserve quota readings with one checked menu item");
        BOOL fullQuotaFits=YES;
        for (NSString *theme in ThemeKeys()) {
            app.theme=theme; [app applyTheme]; app.percentLabel.stringValue=@"100%"; [app fitPercentLabel];
            fullQuotaFits &= app.percentLabel.attributedStringValue.size.width<=NSWidth(app.percentLabel.frame)-3 && NSMaxY(app.bar.frame)<NSMinY(app.percentLabel.frame);
        }
        Check(fullQuotaFits,@"all themes keep a true 100 percent reading within the number field and clear of the quota bar");
        app.theme=@"storm"; [app applyTheme]; [app updateUI];
        [app buildStatusItem];
        Check(app.statusItem.visible && !app.statusItem.button.image.template && [app.statusItem.button.toolTip containsString:@"当前剩余 90%"] && [app.statusItem.menu itemWithTitle:@"显示桌面卡片"].target==app,@"colored menu bar quota restores a working card entry and uses the current quota");
        NSMutableSet *badgeStyles=[NSMutableSet set];
        for(NSString *theme in ThemeKeys()) { app.theme=theme; [app applyTheme]; [app updateUI]; [badgeStyles addObject:app.statusItem.button.image.TIFFRepresentation]; }
        Check(badgeStyles.count==3,@"switching the card theme also changes the rendered status badge");
        NSDictionary *savedUsage=app.usage;
        app.usage=Usage(90,NSDate.date.timeIntervalSince1970-1,@"a"); [app updateUI];
        Check([app.statusItem.button.toolTip containsString:@"上次剩余 10%"] && [app.titleLabel.stringValue containsString:@"上次剩余"] &&
              [app.resetLabel.stringValue isEqual:@"重置待确认"] && [app.usedLabel.stringValue containsString:@"暂无法估算"],
              @"expired quota stays visible without a current estimate until the next refresh");
        app.usage=nil; app.readError=@"fixture"; [app updateUI];
        Check([app.statusItem.button.toolTip containsString:@"额度尚未读取"] && ![app.statusItem.button.toolTip containsString:@"0%"],@"missing status quota stays unknown instead of becoming zero");
        app.usage=savedUsage; app.readError=nil; app.theme=@"storm"; [app applyTheme]; [app updateUI];
        app.refreshing=YES; Check(![[app cardMenu] itemWithTitle:@"立即刷新"].enabled,@"refresh menu item is disabled during an active request"); app.refreshing=NO;
        [app.window orderFront:nil]; [app.window cancelOperation:nil]; [app windowShouldClose:app.window];
        Check(app.window.visible,@"escape and close cannot strand the card without a menu bar entry");
        NSString *frameName=[@"CWCardTest-" stringByAppendingString:NSUUID.UUID.UUIDString];
        [app.window setFrameAutosaveName:frameName]; NSRect moved=app.window.frame; moved.origin=NSMakePoint(120,140); [app.window setFrame:moved display:NO];
        [app windowDidMove:[NSNotification notificationWithName:NSWindowDidMoveNotification object:app.window]];
        NSWindow *restored=[[DetailWindow alloc] initWithContentRect:NSMakeRect(0,0,360,270) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        BOOL didRestore=[restored setFrameUsingName:frameName force:YES];
        if (!didRestore || !NSEqualPoints(restored.frame.origin,moved.origin)) fprintf(stderr,"Frame restore: %d saved=%s actual=%s restored=%s\n",didRestore,NSStringFromRect(moved).UTF8String,app.window.stringWithSavedFrame.UTF8String,NSStringFromRect(restored.frame).UTF8String);
        Check(didRestore && NSEqualPoints(restored.frame.origin,moved.origin),@"dragged card position survives window restoration");
        [app.window setFrameAutosaveName:@""]; [NSWindow removeFrameUsingName:frameName]; [app.window orderOut:nil];
        NSMutableDictionary *dual = [app.usage mutableCopy]; dual[@"short"] = @{@"usedPercent":@20,@"windowDurationMins":@300,@"resetsAt":@1900000000}; app.usage = dual; [app updateUI];
        Check(!app.shortLabel.hidden && [app.shortLabel.stringValue containsString:@"5 小时额度剩余 80%"],@"short quota and its countdown appear when supplied");
        Check(fabs(app.window.contentView.frame.size.height-compactHeight-42*0.9)<=1 && NSMaxY(app.shortLabel.frame) < NSMinY(app.resetLabel.frame),@"optional short quota expands the layout without overlapping reset information");
        app.readError = @"fixture failure"; [app updateUI]; Check([app.percentLabel.stringValue isEqual:@"90%"] && [app.statusLabel.stringValue containsString:@"已过期"],@"failed refresh retains last successful display with stale warning");
        Check([app.statusItem.button.toolTip containsString:@"上次剩余 90%"] && [app.statusItem.button.toolTip containsString:@"已过期"],@"status badge retains cached quota with an explicit stale description");
        Check([app.titleLabel.stringValue containsString:@"上次剩余"] && [app.usedLabel.stringValue containsString:@"暂无法估算"],@"cached quota is not labelled current after a refresh failure");
        Check(NSMaxY(app.errorLabel.frame)<NSMinY(app.shortResetLabel.frame) && NSMaxY(app.shortLabel.frame)<NSMinY(app.statusLabel.frame),@"combined short quota and stale warning stay clear of the footer");
        app.refreshing = YES; [app refresh]; Check(!app.reader,@"repeat refresh is coalesced"); app.refreshing = NO;
        setenv("CODEX_CLI_PATH",mock.UTF8String,1); setenv("CW_MOCK_MODE","check-error",1);
        RefreshHistory *scheduledHistory = [[RefreshHistory alloc] initWithPath:[root stringByAppendingPathComponent:@"scheduled-history.json"]];
        app.history = scheduledHistory; app.lastRefresh = NSDate.distantPast;
        app.refreshTimer = [NSTimer scheduledTimerWithTimeInterval:0.02 target:app selector:@selector(refresh) userInfo:nil repeats:NO];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
        while (([app.lastRefresh isEqual:NSDate.distantPast] || app.refreshing) && deadline.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        Check(scheduledHistory.savedOnWorker && !app.refreshing && !app.historyError,@"scheduled refresh completes the history write off the main thread");
        NSString *fixtureKey = CWAccountKey(@{@"type":@"chatgpt",@"id":@"fixture"});
        Check([app.history rowsForAccount:fixtureKey].count == 1 && app.usage[@"tokenError"],@"timer callback saves quota even when account verification fails");
        NSDate *savedAt = [NSDate dateWithTimeIntervalSince1970:[app.history.data[@"accounts"][fixtureKey][@"lastSample"][@"at"] doubleValue]];
        [app refresh]; deadline = [NSDate dateWithTimeIntervalSinceNow:3];
        while (app.refreshing && deadline.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
        Check([app.history.data[@"accounts"][fixtureKey][@"lastSample"][@"at"] doubleValue] == savedAt.timeIntervalSince1970,@"manual or five-minute refresh does not write another hourly sample");
        [app windowShouldClose:app.window]; Check(!app.stopping,@"closing window leaves daily recorder running");
        [NSApp addObserver:app forKeyPath:@"currentSystemPresentationOptions" options:0 context:NULL];
        [app applicationWillTerminate:[NSNotification notificationWithName:NSApplicationWillTerminateNotification object:NSApp]]; Check(app.stopping,@"quit stops timers and future refreshes");
        NSString *resources = [[[NSString stringWithUTF8String:__FILE__] stringByDeletingLastPathComponent].stringByDeletingLastPathComponent stringByAppendingPathComponent:@"Resources"];
        NSString *unsafeTitle=@"中文 📝 <<</script><script>alert(1)</script> __CW_UI_JS__ __CW_DATA__ <";
        NSDictionary *reportProfile = @{@"days":@{},@"activity":@{@"threads":@[@{@"title":unsafeTitle}]}};
        NSString *htmlPath = [root stringByAppendingPathComponent:@"report.html"];
        Check(CWWriteAnalysis(reportProfile,resources,htmlPath,&error),@"standalone HTML report is generated from bundled assets");
        NSString *coverHTML=[NSString stringWithContentsOfFile:htmlPath encoding:NSUTF8StringEncoding error:nil];
        Check([coverHTML containsString:@"data:image/jpeg;base64,/9j/"] && ![coverHTML containsString:@"__CW_COVER__"],@"analysis cover is embedded in the standalone report without an external image dependency");
        NSString *report = [NSString stringWithContentsOfFile:htmlPath encoding:NSUTF8StringEncoding error:nil];
        NSRange jsonStart = [report rangeOfString:@"<script type=\"application/json\" id=\"usage-data\">"];
        NSString *afterStart = [report substringFromIndex:NSMaxRange(jsonStart)];
        NSString *embeddedJSON = [afterStart substringToIndex:[afterStart rangeOfString:@"</script>"].location];
        NSDictionary *roundTrip = [NSJSONSerialization JSONObjectWithData:[embeddedJSON dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
        Check([report containsString:@"\\u003c"] && [roundTrip[@"activity"][@"threads"][0][@"title"] isEqual:unsafeTitle] && ![embeddedJSON containsString:@"<"],@"multilingual titles round-trip without closing the JSON script or replacing page code");
        UsageHistory *dailyHistory = [[UsageHistory alloc] initWithPath:[root stringByAppendingPathComponent:@"daily-history.json"]];
        NSDate *midnight = Date(@"2026-10-13 00:00:00"), *one = Date(@"2026-10-13 01:00:00");
        long nextReset = Date(@"2026-10-19 13:33:25").timeIntervalSince1970;
        [dailyHistory recordUsage:Usage(20,nextReset,@"a") at:midnight error:nil];
        NSDictionary *zeroProfile = dailyHistory.data[@"accounts"][@"a"];
        Check([CWDailyQuotaStatus(zeroProfile,zeroProfile[@"lastSample"],midnight)[@"value"] isEqual:@0],@"complete midnight baseline distinguishes known zero from missing data");
        [dailyHistory recordUsage:Usage(26,nextReset,@"a") at:one error:nil];
        NSDictionary *dailyProfile = dailyHistory.data[@"accounts"][@"a"];
        NSMutableDictionary *q = [dailyProfile[@"lastSample"] mutableCopy]; q[@"used"] = @32; q[@"at"] = @(one.timeIntervalSince1970+300);
        NSDate *now = [NSDate dateWithTimeIntervalSince1970:[q[@"at"] doubleValue]];
        Check([CWDailyQuotaStatus(dailyProfile,q,now)[@"value"] isEqual:@12],@"today usage subtracts complete midnight baseline from current server total");
        NSMutableArray *cases = [NSMutableArray arrayWithObject:@{@"profile":dailyProfile,@"quota":q,@"now":@(now.timeIntervalSince1970)}];
        for (NSString *flag in @[@"quotaChanged",@"gapObserved",@"resetObserved",@"discontinuity"]) {
            NSMutableDictionary *p = [NSJSONSerialization JSONObjectWithData:[NSJSONSerialization dataWithJSONObject:dailyProfile options:0 error:nil] options:NSJSONReadingMutableContainers error:nil]; p[@"days"][@"2026-10-13"][flag] = @YES;
            NSDictionary *status=CWDailyQuotaStatus(p,q,now);
            Check([status[@"kind"] isEqual:@"complete"] && [status[@"value"] isEqual:@12],[NSString stringWithFormat:@"legacy %@ metadata does not override complete quota readings",flag]);
            [cases addObject:@{@"profile":p,@"quota":q,@"now":@(now.timeIntervalSince1970)}];
        }
        NSMutableDictionary *late = [NSJSONSerialization JSONObjectWithData:[NSJSONSerialization dataWithJSONObject:dailyProfile options:0 error:nil] options:NSJSONReadingMutableContainers error:nil]; late[@"days"][@"2026-10-13"][@"firstAt"] = @(midnight.timeIntervalSince1970+60);
        NSDictionary *lateStatus=CWDailyQuotaStatus(late,q,now);
        Check([lateStatus[@"kind"] isEqual:@"complete"] && [lateStatus[@"value"] isEqual:@12],@"legacy daily summary timing does not override the saved midnight baseline");
        [cases addObject:@{@"profile":late,@"quota":q,@"now":@(now.timeIntervalSince1970)}];
        NSMutableDictionary *missingBaseline = [NSJSONSerialization JSONObjectWithData:[NSJSONSerialization dataWithJSONObject:dailyProfile options:0 error:nil] options:NSJSONReadingMutableContainers error:nil];
        for (NSString *key in [missingBaseline[@"hourlySamples"] allKeys]) if ([missingBaseline[@"hourlySamples"][key][@"at"] doubleValue]==midnight.timeIntervalSince1970) [missingBaseline[@"hourlySamples"] removeObjectForKey:key];
        [missingBaseline[@"days"][@"2026-10-13"] removeObjectsForKeys:@[@"firstAt",@"firstUsedPercent",@"firstReset"]];
        [missingBaseline[@"quotaBaselines"] removeObjectForKey:@"2026-10-13"];
        NSIndexSet *midnightRows=[missingBaseline[@"recentQuotaSamples"] indexesOfObjectsPassingTest:^BOOL(NSDictionary *row, NSUInteger idx, BOOL *stop) { return [row[@"at"] doubleValue]==midnight.timeIntervalSince1970; }];
        [missingBaseline[@"recentQuotaSamples"] removeObjectsAtIndexes:midnightRows];
        Check([CWDailyQuotaStatus(missingBaseline,q,now)[@"kind"] isEqual:@"partial"],@"missing midnight readings across all sources keep daily usage partial");
        [cases addObject:@{@"profile":missingBaseline,@"quota":q,@"now":@(now.timeIntervalSince1970)}];
        NSMutableDictionary *resetQuota = [q mutableCopy]; resetQuota[@"at"] = @(Date(@"2026-10-13 16:00:00").timeIntervalSince1970); resetQuota[@"reset"] = @(Date(@"2026-10-20 13:33:25").timeIntervalSince1970);
        NSDictionary *resetStatus = CWDailyQuotaStatus(nil,resetQuota,Date(@"2026-10-13 16:00:00"));
        Check([resetStatus[@"label"] isEqual:@"今日重置后已用"] && [resetStatus[@"value"] isEqual:@32] && [resetStatus[@"detail"] containsString:@"推算"],@"reset today includes use before startup and states inferred cycle boundary");
        [cases addObject:@{@"profile":@{},@"quota":resetQuota,@"now":resetQuota[@"at"]}];
        Check([CWDailyQuotaStatus(nil,resetQuota,Date(@"2026-10-14 00:00:00"))[@"kind"] isEqual:@"partial"],@"cached previous-day quota is not today usage");
        for (NSDictionary *c in cases) {
            NSDictionary *profile=c[@"profile"] ?: @{};
            NSDictionary *input = @{@"days":[profile[@"days"] allValues] ?: @[],@"hourlySamples":[profile[@"hourlySamples"] allValues] ?: @[],
                @"sessionQuotaSamples":[profile[@"sessionQuotaSamples"] allValues] ?: @[],@"quotaBaselines":[profile[@"quotaBaselines"] allValues] ?: @[],
                @"recentQuotaSamples":profile[@"recentQuotaSamples"] ?: @[],@"resetEvents":[profile[@"resetEvents"] allValues] ?: @[],
                @"legacyResetEvents":[profile[@"legacyResetEvents"] allValues] ?: @[],@"today":CWDateKey([NSDate dateWithTimeIntervalSince1970:[c[@"now"] doubleValue]])};
            NSString *dataJSON = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:input options:0 error:nil] encoding:NSUTF8StringEncoding];
            NSString *quotaJSON = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:c[@"quota"] options:0 error:nil] encoding:NSUTF8StringEncoding];
            NSDictionary *jsStatus = [[js evaluateScript:[NSString stringWithFormat:@"CWAnalysis.dailyQuotaStatus(%@,%@)",dataJSON,quotaJSON]] toDictionary];
            Check([jsStatus isEqual:CWDailyQuotaStatus(c[@"profile"],c[@"quota"],[NSDate dateWithTimeIntervalSince1970:[c[@"now"] doubleValue]])],@"native and shared HTML daily quota classification agree");
        }
        NSDate *gameNow = Date(@"2026-10-13 12:00:00"); double gameAt = gameNow.timeIntervalSince1970;
        NSDictionary *gameQuota = @{@"at":@(gameAt),@"used":@40,@"duration":@10080,@"reset":@(gameAt+5*86400),@"limitId":@"codex"};
        NSDictionary *gain = CWQuotaGameStatus(@{},gameQuota,gameNow);
        NSDictionary *ending = @{@"at":@(gameAt),@"used":@85,@"duration":@10080,@"reset":@(gameAt+60),@"limitId":@"codex"};
        Check([CWQuotaGameStatus(nil,ending,[gameNow dateByAddingTimeInterval:59])[@"netPoints"] isKindOfClass:NSNumber.class] &&
              CWQuotaGameStatus(nil,ending,[gameNow dateByAddingTimeInterval:60])[@"netPoints"] == NSNull.null,
              @"reset estimate expires at the scheduled boundary");
        Check(fabs([gain[@"netPoints"] doubleValue]-(40-200.0/7))<1e-9 && [gain[@"delayDays"] isEqual:@2] && [gain[@"dailyLevel"] isEqual:@"unknown"],@"reset game subtracts postponement budget without inventing daily use");
        NSMutableDictionary *lossQuota = [gameQuota mutableCopy]; lossQuota[@"used"] = @18; lossQuota[@"reset"] = @(gameAt+2*86400);
        NSDictionary *completeGame = @{@"days":@{@"2026-10-13":@{@"date":@"2026-10-13",@"firstAt":@(Date(@"2026-10-13 00:00:00").timeIntervalSince1970),@"firstUsedPercent":@0,@"firstReset":lossQuota[@"reset"],@"lastAt":@(gameAt),@"lastUsedPercent":@18,@"longDurationMins":@10080,@"limitId":@"codex"}}};
        NSDictionary *loss = CWQuotaGameStatus(completeGame,lossQuota,gameNow);
        Check([loss[@"dailyLevel"] isEqual:@"above"] && fabs([loss[@"netPoints"] doubleValue]-(18-500.0/7))<1e-9,@"one high-use day does not imply positive early-reset gain for the whole cycle");
        NSMutableDictionary *fragmentQuota = [gameQuota mutableCopy]; fragmentQuota[@"used"] = @5; fragmentQuota[@"reset"] = @(gameAt+604800-7200);
        NSDictionary *fragmentGame = CWQuotaGameStatus(@{},fragmentQuota,gameNow);
        Check([fragmentGame[@"dailyLevel"] isEqual:@"fragment_below"] && [fragmentGame[@"dailyText"] containsString:@"全天未知"],@"low post-reset fragment is never labelled a low full day");
        NSMutableArray *gameCases = [NSMutableArray arrayWithArray:@[@{@"profile":@{},@"quota":gameQuota,@"now":@(gameAt)},@{@"profile":completeGame,@"quota":lossQuota,@"now":@(gameAt)},@{@"profile":@{},@"quota":fragmentQuota,@"now":@(gameAt)}]];
        for (NSDictionary *changes in @[@{@"source":@"cached"},@{@"duration":@300},@{@"reset":NSNull.null},@{@"at":@(gameAt-3901)},@{@"reset":@(gameAt+4.5*86400)}]) {
            NSMutableDictionary *changed = [gameQuota mutableCopy]; [changed addEntriesFromDictionary:changes]; [gameCases addObject:@{@"profile":@{},@"quota":changed,@"now":@(gameAt)}];
        }
        for (NSNumber *points in @[@2,@20]) [gameCases addObject:@{@"profile":@{@"days":@{@"2026-10-13":@{@"date":@"2026-10-13",@"observedQuotaPoints":points,@"longDurationMins":@10080,@"limitId":@"codex"}}},@"quota":gameQuota,@"now":@(gameAt)}];
        for (NSDictionary *c in gameCases) {
            NSDictionary *input = @{@"days":[c[@"profile"][@"days"] allValues] ?: @[],@"today":@"2026-10-13"};
            NSString *inputJSON = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:input options:0 error:nil] encoding:NSUTF8StringEncoding];
            NSString *quotaJSON = [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:c[@"quota"] options:0 error:nil] encoding:NSUTF8StringEncoding];
            NSDictionary *webGame = [[js evaluateScript:[NSString stringWithFormat:@"CWAnalysis.quotaGameStatus(%@,%@,%@)",inputJSON,quotaJSON,c[@"now"]]] toDictionary];
            NSDictionary *nativeGame = CWQuotaGameStatus(c[@"profile"],c[@"quota"],[NSDate dateWithTimeIntervalSince1970:[c[@"now"] doubleValue]]);
            if (![webGame isEqual:nativeGame]) for (NSString *key in nativeGame) if (![nativeGame[key] isEqual:webGame[key]]) fprintf(stderr,"Game mismatch %s: native=%s web=%s\n",key.UTF8String,[nativeGame[key] description].UTF8String,[webGame[key] description].UTF8String);
            Check([webGame isEqual:nativeGame],@"native and SVG game calculations agree for positive, negative, partial and unknown data");
        }
        [js evaluateScript:@"var t=new Date('2026-10-12T00:00:00').getTime()/1000; var q=(at,used,start)=>({at:t+at,used,reset:t+start+604800,duration:10080,limitId:'codex'}); var sum=rows=>CWAnalysis.cumulativeQuota({hourlySamples:rows},'2026-10-12','2026-10-18');"];
        Check([[js evaluateScript:@"sum([q(3600,50,0),q(90000,50,86400)]).points===100 && sum([q(3600,50,0),q(7200,50,0),q(90000,50,86400)]).points===100"] toBool],@"two 50-percent cycles add to 100 without counting repeated readings twice");
        Check([[js evaluateScript:@"sum([q(3600,100,0),q(90000,100,86400),q(176400,100,172800)]).points===300"] toBool],@"cumulative allowance is not capped at 100 percent");
        Check([[js evaluateScript:@"sum([q(3600,50,-86400)]).points===null && sum([q(3600,50,-86400),q(7200,60,-86400)]).points===10"] toBool],@"a cycle that began before the week only contributes observed in-week growth");
        Check([[js evaluateScript:@"sum([q(3600,50,0),q(7200,50,1),q(10800,55,1)]).points===55 && sum([q(3600,50,0),q(7200,40,0),q(10800,55,0)]).points===55"] toBool],@"reset-date corrections and counter dips never create another full allowance");
        Check([[js evaluateScript:@"sum([q(3600,50,0),{...q(7200,60,0),limitId:'other'}]).incompatible && sum([]).points===null && sum([q(3600,0,0)]).points===0 && sum([q(3600,0,0)]).partial"] toBool],@"mixed meters are rejected and unknown remains distinct from an observed zero");
        Check([[js evaluateScript:@"CWAnalysis.cumulativeQuota({hourlySamples:[q(3600,50,0),q(90000,50,86400)]},'2026-10-13','2026-10-13').points===50 && CWAnalysis.cumulativeQuota({hourlySamples:[q(3600,50,0),q(90000,50,86400)]},'2026-10-01','2026-10-31').points===100"] toBool],@"calendar day and month totals include the correct reset segments");
        Check([[js evaluateScript:@"sum([q(3600,50,0),q(172800,10,86400)]).points===60 && sum([{...q(3600,50,0),source:'cached'}]).points===null"] toBool],@"long gaps retain a lower bound while cached current readings do not add usage");
        [js evaluateScript:@"var days=[{date:'2026-01-31',tokens:10},{date:'2026-02-01',tokens:20},{date:'2026-02-02',tokens:0}];"];
        Check([[js evaluateScript:@"JSON.stringify(CWAnalysis.aggregate(days,'month','2026-01-31','2026-02-03').map(r=>r.tokens)) === '[10,20]'"] toBool],@"calendar-month aggregation crosses month boundary correctly");
        Check([[js evaluateScript:@"CWAnalysis.aggregate(days,'week','2026-01-31','2026-02-03').length === 2 && CWAnalysis.period('2026-02-01','week') === '2026-01-26'"] toBool],@"weekly buckets start on Monday across month boundary");
        Check([[js evaluateScript:@"CWAnalysis.totals(days,'2026-01-31','2026-02-03').knownDays === 3 && CWAnalysis.totals(days,'2026-01-31','2026-02-03').average === 10 && CWAnalysis.aggregate(days,'day','2026-02-03','2026-02-03')[0].tokens === null"] toBool],@"real zero counts as returned while missing days stay unknown");
        Check([[js evaluateScript:@"CWAnalysis.aggregate([{date:'2026-01-01',observedQuotaPoints:2,limitId:'a',longDurationMins:10080},{date:'2026-01-02',observedQuotaPoints:3,limitId:'b',longDurationMins:300}],'month','2026-01-01','2026-01-02')[0].quotaPoints === null"] toBool],@"analysis never adds percentages from incompatible quota windows");
        Check([[js evaluateScript:@"CWAnalysis.tasks({threads:[{title:'Fix quota',cwd:'/project',updatedDay:'2026-02-01',updatedAt:1}]},'2026-02-01','2026-02-01','quota').length === 1 && CWAnalysis.tasks({threads:[{title:'Fix quota',cwd:'/project',updatedDay:'2026-02-01',updatedAt:1}]},'2026-02-02','2026-02-02').length === 0"] toBool],@"work title search and latest-activity date filter agree");
        [js evaluateScript:@"var complete=[]; for (var n=0;n<14;n++) complete.push({date:CWAnalysis.addDays('2026-10-05',n),tokens:n<7?10:20});"];
        Check([[js evaluateScript:@"CWAnalysis.comparison(complete,'week','2026-10-13').change === 100 && CWAnalysis.comparison(complete.filter(r=>r.date !== '2026-10-12'),'week','2026-10-13').change === null"] toBool],@"same-weekday comparison requires complete data and never fills missing dates");
        Check([[js evaluateScript:@"(()=>{const zero=complete.map(r=>({...r,tokens:0})),c=CWAnalysis.comparison(zero,'week','2026-10-13');return c.complete && c.change===null && c.current.tokens===0 && c.previous.tokens===0})()"] toBool],@"a fully reported zero base has no defined percentage change, even for two zeros");
        Check([[js evaluateScript:@"(()=>{const rows=[{date:'2026-09-19',tokens:5000},...['09-20','09-22','09-24','10-02','10-04','10-06','10-07'].map(d=>({date:'2026-'+d,tokens:100})),{date:'2026-10-18',tokens:200},{date:'2026-10-20',tokens:500}];const r=CWAnalysis.insights(rows.reverse(),'2026-10-18','2026-10-19');return r.comparableDays===1 && r.highDays.length===1 && r.highDays[0].knownDays===7 && r.highDays[0].factor===2 && r.highDays[0].date==='2026-10-18'})()"] toBool],@"high-use baseline includes day minus 28, excludes the current day and ignores missing dates");
        Check([[js evaluateScript:@"CWAnalysis.comparison(complete,'month','2026-03-31').current.expectedDays === 31 && CWAnalysis.comparison(complete,'month','2026-03-31').previous.expectedDays === 28 && !CWAnalysis.comparison(complete,'month','2026-03-31').complete"] toBool],@"different month lengths do not produce misleading growth percentages");
        Check([[js evaluateScript:@"CWAnalysis.projects([{id:'t',date:'2026-10-12',project:'p',cwd:'/p'},{id:'t',date:'2026-10-13',project:'p',cwd:'/p'}])[0].count === 1 && CWAnalysis.projects([{id:'t',date:'2026-10-12',project:'p',cwd:'/p'},{id:'t',date:'2026-10-13',project:'p',cwd:'/p'}])[0].activeDays === 2"] toBool],@"daily observations do not double-count project task totals");
        Check([[js evaluateScript:@"CWAnalysis.insights(complete.concat([{date:'2026-10-19',tokens:200}]),'2026-10-19','2026-10-19').highDays[0].factor > 2 && CWAnalysis.insights([{date:'2026-10-19',tokens:200}],'2026-10-19','2026-10-19').highDays.length === 0"] toBool],@"high-use dates require a prior baseline and enough known dates");
        Check([[js evaluateScript:@"var q={days:[{date:'2026-10-13',observedQuotaPoints:18}],hourlySamples:[{date:'2026-10-13',at:1,used:30}],currentQuota:{date:'2026-10-13',at:2,used:31,source:'refresh'}}; CWAnalysis.quotaStatus(q).remaining === 69 && CWAnalysis.quotaStatus(q).used === 31 && CWAnalysis.quotaStatus(q,'2026-09-01','2026-09-30') === null"] toBool],@"HTML uses latest server quota and never turns sample growth into total consumption");
        Check([[js evaluateScript:@"CWAnalysis.quotaStatus({days:[],hourlySamples:[{at:1,used:0}]}).remaining === 100 && CWAnalysis.quotaStatus({days:[],hourlySamples:[]}) === null && CWAnalysis.quotaStatus({days:[],hourlySamples:[{at:1,used:90},{at:2,used:2}]}).remaining === 98"] toBool],@"quota display preserves real zero, unknown values and post-reset usage without summing cycles");
        printf("%lu native checks passed\n",(unsigned long)passed);
    } return 0;
}
