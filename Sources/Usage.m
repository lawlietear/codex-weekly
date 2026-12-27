#import "Usage.h"
#import "SessionQuota.h"
#import <JavaScriptCore/JavaScriptCore.h>
#import <CommonCrypto/CommonDigest.h>
#import <signal.h>

static NSError *CWError(NSString *message) {
    return [NSError errorWithDomain:@"CodexWeekly" code:1 userInfo:@{NSLocalizedDescriptionKey:message}];
}
BOOL CWNumber(id value) {
    return [value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID() && isfinite([value doubleValue]);
}
static NSDictionary *CWWindow(id value) {
    if (![value isKindOfClass:NSDictionary.class] || !CWNumber(value[@"usedPercent"]) || !CWNumber(value[@"windowDurationMins"]) || [value[@"windowDurationMins"] integerValue] <= 0) return nil;
    return @{@"usedPercent":@(MAX(0, MIN(100, [value[@"usedPercent"] doubleValue]))),
             @"windowDurationMins":value[@"windowDurationMins"],
             @"resetsAt":CWNumber(value[@"resetsAt"]) ? value[@"resetsAt"] : NSNull.null};
}
NSDictionary *CWParseLimits(NSDictionary *result, NSError **error) {
    if (![result isKindOfClass:NSDictionary.class]) { if (error) *error = CWError(@"账户没有返回额度"); return nil; }
    NSDictionary *buckets = [result[@"rateLimitsByLimitId"] isKindOfClass:NSDictionary.class] ? result[@"rateLimitsByLimitId"] : nil;
    NSDictionary *snapshot = [buckets[@"codex"] isKindOfClass:NSDictionary.class] ? buckets[@"codex"] : nil;
    if (!CWWindow(snapshot[@"primary"]) && !CWWindow(snapshot[@"secondary"])) snapshot = nil;
    NSString *limitID = snapshot ? @"codex" : nil;
    if (!snapshot) {
        NSInteger longest = 0;
        for (NSString *key in [[buckets allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
            id candidate = buckets[key];
            if (![candidate isKindOfClass:NSDictionary.class]) continue;
            for (NSString *name in @[@"primary", @"secondary"]) {
                NSDictionary *w = CWWindow(candidate[name]);
                if ([w[@"windowDurationMins"] integerValue] > longest) { snapshot = candidate; limitID = key; longest = [w[@"windowDurationMins"] integerValue]; }
            }
        }
    }
    if (!snapshot) { snapshot = [result[@"rateLimits"] isKindOfClass:NSDictionary.class] ? result[@"rateLimits"] : nil; limitID = [snapshot[@"limitId"] isKindOfClass:NSString.class] ? snapshot[@"limitId"] : @"codex"; }
    NSMutableArray *windows = [NSMutableArray array];
    for (NSString *name in @[@"primary", @"secondary"]) { NSDictionary *w = CWWindow(snapshot[name]); if (w) [windows addObject:w]; }
    [windows sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) { return [a[@"windowDurationMins"] compare:b[@"windowDurationMins"]]; }];
    if (!windows.count) { if (error) *error = CWError(@"账户没有返回可用额度窗口"); return nil; }
    NSMutableDictionary *usage = [@{@"long":windows.lastObject, @"limitId":limitID ?: @"codex"} mutableCopy];
    if (windows.count > 1) usage[@"short"] = windows.firstObject;
    return usage;
}
static NSDateFormatter *CWDayFormatter(void) {
    static NSDateFormatter *formatter;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        formatter = [NSDateFormatter new];
        formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.timeZone = NSTimeZone.localTimeZone;
        formatter.dateFormat = @"yyyy-MM-dd";
        formatter.lenient = NO;
    });
    return formatter;
}
NSString *CWDateKey(NSDate *date) {
    return [CWDayFormatter() stringFromDate:date];
}
NSString *CWResetText(id timestamp, NSDate *now) {
    if (!CWNumber(timestamp) || [timestamp doubleValue] <= 0) return @"重置时间未知";
    NSInteger minutes = MAX(0, (NSInteger)floor(([timestamp doubleValue] - now.timeIntervalSince1970) / 60));
    NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"MM-dd HH:mm";
    NSString *duration;
    if ([timestamp doubleValue] <= now.timeIntervalSince1970) return [@"重置待确认 · " stringByAppendingString:[f stringFromDate:[NSDate dateWithTimeIntervalSince1970:[timestamp doubleValue]]]];
    if (minutes >= 1440) duration = [NSString stringWithFormat:@"%ld天%ld小时%ld分", minutes/1440, minutes%1440/60, minutes%60];
    else if (minutes >= 60) duration = [NSString stringWithFormat:@"%ld小时%ld分", minutes/60, minutes%60];
    else duration = [NSString stringWithFormat:@"%ld分", minutes];
    return [NSString stringWithFormat:@"%@后重置 · %@", duration, [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:[timestamp doubleValue]]]];
}
NSString *CWAccountKey(NSDictionary *account) {
    if (![account isKindOfClass:NSDictionary.class] || ![account[@"type"] isEqual:@"chatgpt"]) return nil;
    NSString *identity = [account[@"id"] isKindOfClass:NSString.class] ? account[@"id"] : account[@"email"];
    if (![identity isKindOfClass:NSString.class] || !identity.length) return nil;
    NSData *bytes = [identity dataUsingEncoding:NSUTF8StringEncoding]; unsigned char hash[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(bytes.bytes, (CC_LONG)bytes.length, hash);
    NSMutableString *key = [NSMutableString string]; for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) [key appendFormat:@"%02x", hash[i]];
    return key;
}

@interface CodexUsageReader ()
@property(nonatomic) NSTask *task;
@property(atomic) BOOL cancelled;
@end
@implementation CodexUsageReader
+ (NSString *)discoverCLI {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *home = NSHomeDirectory();
    NSMutableArray *paths = [NSMutableArray array];
    NSString *override = NSProcessInfo.processInfo.environment[@"CODEX_CLI_PATH"];
    if (override.length) [paths addObject:override.stringByExpandingTildeInPath];
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:@"codexPath"];
    if (saved.length) [paths addObject:saved];
    [paths addObjectsFromArray:@[@"/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex", @"/Applications/Codex.app/Contents/Resources/codex", [home stringByAppendingPathComponent:@".local/bin/codex"], @"/opt/homebrew/bin/codex", @"/usr/local/bin/codex"]];
    for (NSString *dir in [NSProcessInfo.processInfo.environment[@"PATH"] componentsSeparatedByString:@":"]) if (dir.length) [paths addObject:[dir stringByAppendingPathComponent:@"codex"]];
    // GUI apps do not inherit mise shell shims. Discover installed runtimes directly.
    NSString *runtimes = [home stringByAppendingPathComponent:@".local/share/mise/installs/node"];
    for (NSString *version in [[fm contentsOfDirectoryAtPath:runtimes error:nil] sortedArrayUsingSelector:@selector(compare:)].reverseObjectEnumerator) [paths addObject:[[runtimes stringByAppendingPathComponent:version] stringByAppendingPathComponent:@"bin/codex"]];
    for (NSString *path in paths) { BOOL directory = NO; if ([fm fileExistsAtPath:path isDirectory:&directory] && !directory && [fm isExecutableFileAtPath:path]) return path; }
    return nil;
}
- (void)cancel {
    @synchronized(self) { self.cancelled = YES; if (self.task.running) [self.task terminate]; }
}
- (NSDictionary *)readUsage:(NSError **)error {
    NSString *path = self.cliPath ?: CodexUsageReader.discoverCLI;
    if (!path) { if (error) *error = CWError(@"未找到 Codex CLI，请使用“路径”选择本机 CLI"); return nil; }
    NSTask *task = [NSTask new]; task.executableURL = [NSURL fileURLWithPath:path]; task.arguments = @[@"app-server", @"--stdio"];
    NSPipe *input = NSPipe.pipe, *output = NSPipe.pipe, *diagnostics = NSPipe.pipe;
    task.standardInput = input; task.standardOutput = output; task.standardError = diagnostics;
    NSMutableData *buffer = [NSMutableData data]; NSMutableDictionary *responses = [NSMutableDictionary dictionary];
    dispatch_semaphore_t signal = dispatch_semaphore_create(0);
    output.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
        NSData *chunk = handle.availableData; if (!chunk.length) { dispatch_semaphore_signal(signal); return; }
        @synchronized(responses) {
            [buffer appendData:chunk];
            NSData *newline = [@"\n" dataUsingEncoding:NSUTF8StringEncoding];
            while (YES) {
                NSRange r = [buffer rangeOfData:newline options:0 range:NSMakeRange(0, buffer.length)]; if (r.location == NSNotFound) break;
                NSData *line = [buffer subdataWithRange:NSMakeRange(0,r.location)]; [buffer replaceBytesInRange:NSMakeRange(0,r.location+1) withBytes:NULL length:0];
                id m = [NSJSONSerialization JSONObjectWithData:line options:0 error:nil];
                if ([m isKindOfClass:NSDictionary.class] && [m[@"id"] isKindOfClass:NSNumber.class]) responses[m[@"id"]] = m;
                dispatch_semaphore_signal(signal);
            }
        }
    };
    // Drain stderr independently; it must never be interpreted as protocol data.
    diagnostics.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) { (void)handle.availableData; };
    task.terminationHandler = ^(NSTask *t) { dispatch_semaphore_signal(signal); };
    @synchronized(self) {
        if (self.cancelled) { if (error) *error = CWError(@"读取已取消"); output.fileHandleForReading.readabilityHandler = nil; diagnostics.fileHandleForReading.readabilityHandler = nil; return nil; }
        self.task = task;
        if (![task launchAndReturnError:error]) { output.fileHandleForReading.readabilityHandler = nil; diagnostics.fileHandleForReading.readabilityHandler = nil; self.task = nil; return nil; }
    }
    void (^send)(NSDictionary *) = ^(NSDictionary *payload) {
        NSMutableData *data = [[NSJSONSerialization dataWithJSONObject:payload options:0 error:nil] mutableCopy]; [data appendData:[@"\n" dataUsingEncoding:NSUTF8StringEncoding]];
        [input.fileHandleForWriting writeData:data];
    };
    NSDictionary *(^request)(NSNumber *, NSString *, NSDictionary *, NSError **) = ^NSDictionary *(NSNumber *identifier, NSString *method, NSDictionary *params, NSError **e) {
        NSMutableDictionary *payload = [@{@"id":identifier, @"method":method} mutableCopy]; if (params) payload[@"params"] = params;
        @try { send(payload); } @catch (NSException *ex) { if (e) *e = CWError(@"Codex CLI 管道已关闭"); return nil; }
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:15];
        while (deadline.timeIntervalSinceNow > 0) {
            NSDictionary *response; @synchronized(responses) { response = responses[identifier]; }
            if (response) {
                if ([response[@"error"] isKindOfClass:NSDictionary.class]) { if (e) *e = [NSError errorWithDomain:@"CodexWeeklyRPC" code:[response[@"error"][@"code"] integerValue] userInfo:@{NSLocalizedDescriptionKey:[NSString stringWithFormat:@"%@：%@",method,response[@"error"][@"message"] ?: @"请求失败"]}]; return nil; }
                if ([response[@"result"] isKindOfClass:NSDictionary.class]) return response[@"result"];
                if (e) *e = CWError([method stringByAppendingString:@"：返回结构无效"]); return nil;
            }
            if (!task.running || self.cancelled) { if (e) *e = CWError(@"Codex CLI 已退出或读取已取消，请确认已登录"); return nil; }
            dispatch_semaphore_wait(signal, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MIN(0.25,deadline.timeIntervalSinceNow)*NSEC_PER_SEC)));
        }
        if (e) *e = CWError([method stringByAppendingString:@"：15 秒内未响应"]); return nil;
    };
    NSMutableDictionary *result;
    @try {
        if (request(@1,@"initialize",@{@"clientInfo":@{@"name":@"CodexWeekly",@"version":@"2.6.10"}},error)) {
            send(@{@"method":@"initialized"});
            NSError *limitsError = nil;
            NSDictionary *limits = request(@3,@"account/rateLimits/read",nil,&limitsError);
            if (!limits && limitsError.code == -32603 && !self.cancelled) limits = request(@6,@"account/rateLimits/read",nil,&limitsError);
            if (!limits && error) *error = limitsError;
            NSDictionary *parsed = limits ? CWParseLimits(limits,error) : nil;
            if (parsed) {
                result = [parsed mutableCopy];
                BOOL hasAccountID = [limits[@"accountId"] isKindOfClass:NSString.class] && [limits[@"accountId"] length];
                NSDictionary *account = hasAccountID ? @{@"account":@{@"type":@"chatgpt",@"id":limits[@"accountId"]}} : request(@2,@"account/read",@{@"refreshToken":@NO},nil);
                NSString *key = CWAccountKey(account[@"account"]); if (key) result[@"accountKey"] = key;
                else result[@"historyError"] = @"无法识别账户，暂停保存历史以避免混合账户";
                NSError *tokenError = nil; NSDictionary *tokens = request(@4,@"account/usage/read",nil,&tokenError);
                if (tokens) result[@"tokens"] = @{@"summary":[tokens[@"summary"] isKindOfClass:NSDictionary.class] ? tokens[@"summary"] : @{}, @"dailyUsageBuckets":[tokens[@"dailyUsageBuckets"] isKindOfClass:NSArray.class] ? tokens[@"dailyUsageBuckets"] : @[]};
                else result[@"tokenError"] = tokenError.localizedDescription ?: @"此账户没有返回 token 数据";
                // Do not write quota or tokens to the previous account if login changed mid-refresh.
                NSDictionary *after = request(@5,hasAccountID ? @"account/rateLimits/read" : @"account/read",hasAccountID ? nil : @{@"refreshToken":@NO},nil);
                NSString *afterKey = hasAccountID ? CWAccountKey(@{@"type":@"chatgpt",@"id":after[@"accountId"] ?: NSNull.null}) : CWAccountKey(after[@"account"]);
                if (key && afterKey && ![key isEqual:afterKey]) { result = nil; if (error) *error = CWError(@"读取期间账户发生变化，请重新刷新"); }
                else if (key && !afterKey) {
                    [result removeObjectForKey:@"tokens"];
                    if (hasAccountID) result[@"tokenError"] = @"账户复核暂失败，额度已记录，token 保留历史";
                    else { [result removeObjectForKey:@"accountKey"]; result[@"historyError"] = @"无法复核账户，本次仅更新额度，暂停保存历史"; }
                }
                if (result && self.includeActivity) {
                    if (result[@"accountKey"]) result[@"sessionQuotaSamples"]=CWReadSessionQuota(result[@"accountKey"]);
                    NSMutableArray *threads = [NSMutableArray array]; NSMutableSet *ids = [NSMutableSet set];
                    NSError *activityError = nil; BOOL truncated = NO;
                    NSInteger requestID = 100, pages = 0;
                    NSTimeInterval cutoff = NSDate.date.timeIntervalSince1970 - 180*86400;
                    for (NSNumber *archived in @[@NO,@YES]) {
                        NSString *cursor = nil;
                        do {
                            if (pages++ >= 20) { truncated = YES; break; }
                            NSMutableDictionary *params = [@{@"limit":@100,@"sortKey":@"updated_at",@"sourceKinds":@[@"cli",@"vscode",@"appServer"],@"useStateDbOnly":@YES,@"archived":archived} mutableCopy];
                            if (cursor) params[@"cursor"] = cursor;
                            NSDictionary *page = request(@(requestID++),@"thread/list",params,&activityError);
                            if (![page[@"data"] isKindOfClass:NSArray.class]) { activityError = activityError ?: CWError(@"本机任务列表格式无效"); break; }
                            BOOL pastCutoff = NO;
                            for (id thread in page[@"data"]) {
                                if (![thread isKindOfClass:NSDictionary.class] || ![thread[@"id"] isKindOfClass:NSString.class] || !CWNumber(thread[@"updatedAt"])) continue;
                                if ([thread[@"updatedAt"] doubleValue] < cutoff) { pastCutoff = YES; continue; }
                                if ([ids containsObject:thread[@"id"]]) continue;
                                if (threads.count == 1000) { truncated = YES; break; }
                                [ids addObject:thread[@"id"]];
                                NSString *title = [thread[@"name"] isKindOfClass:NSString.class] && [thread[@"name"] length] ? thread[@"name"] : @"未命名任务";
                                NSString *cwd = [thread[@"cwd"] isKindOfClass:NSString.class] ? thread[@"cwd"] : @"";
                                [threads addObject:@{@"id":thread[@"id"],@"title":title,@"project":cwd.lastPathComponent.length ? cwd.lastPathComponent : @"无项目",@"cwd":cwd,@"updatedAt":thread[@"updatedAt"],@"updatedDay":CWDateKey([NSDate dateWithTimeIntervalSince1970:[thread[@"updatedAt"] doubleValue]]),@"archived":archived}];
                            }
                            cursor = [page[@"nextCursor"] isKindOfClass:NSString.class] ? page[@"nextCursor"] : nil;
                            if (pastCutoff || truncated) break;
                        } while (cursor.length && !self.cancelled);
                        if (activityError || truncated || self.cancelled) break;
                    }
                    if (activityError) result[@"activityError"] = activityError.localizedDescription;
                    else result[@"activity"] = @{@"threads":threads,@"updatedAt":@(NSDate.date.timeIntervalSince1970),@"lookbackDays":@180,@"truncated":@(truncated)};
                }
            }
        }
    } @catch (NSException *ex) { if (error) *error = CWError(@"Codex CLI 通信中断"); result = nil; }
    @finally {
        output.fileHandleForReading.readabilityHandler = nil; diagnostics.fileHandleForReading.readabilityHandler = nil;
        @try { [input.fileHandleForWriting closeFile]; } @catch (NSException *ex) {}
        if (task.running) [task terminate];
        NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:1]; while (task.running && deadline.timeIntervalSinceNow > 0) [NSThread sleepForTimeInterval:0.02];
        if (task.running) kill(task.processIdentifier,SIGKILL);
        [task waitUntilExit]; @synchronized(self) { self.task = nil; }
    }
    return result;
}
@end

@interface UsageHistory ()
@property(nonatomic, readwrite) NSString *path;
// A single writer publishes a complete snapshot only after the atomic file write.
@property(atomic) NSMutableDictionary *storage;
@property(nonatomic) NSError *loadError;
@end
static NSDictionary *CWQuotaData(NSDictionary *profile, NSDictionary *quota, NSDate *now) {
    profile=profile ?: @{};
    NSMutableDictionary *data=[@{@"days":[profile[@"days"] allValues] ?: @[],
      @"hourlySamples":[profile[@"hourlySamples"] allValues] ?: @[],
      @"sessionQuotaSamples":[profile[@"sessionQuotaSamples"] allValues] ?: @[],
      @"quotaBaselines":[profile[@"quotaBaselines"] allValues] ?: @[],
      @"recentQuotaSamples":profile[@"recentQuotaSamples"] ?: @[],
      @"resetEvents":[profile[@"resetEvents"] allValues] ?: @[],
      @"legacyResetEvents":[profile[@"legacyResetEvents"] allValues] ?: @[],
      @"today":CWDateKey(now)} mutableCopy];
    data[@"currentQuota"]=quota ?: profile[@"quotaObservation"] ?: profile[@"lastSample"] ?: NSNull.null;
    return data;
}
static id CWQuotaCalculation(NSString *name, NSArray *arguments) {
    // The small card estimate must not wait for a background ledger rebuild.
    static JSContext *contexts[2];
    static dispatch_once_t once[2];
    NSUInteger index = NSThread.isMainThread ? 0 : 1;
    dispatch_once(&once[index], ^{
        contexts[index]=[JSContext new];
        NSString *path=[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:@"analysis-data.js"];
#ifndef CW_BUNDLED_APP
        // Standalone tests and command-line probes run outside the app bundle.
        if (![NSFileManager.defaultManager fileExistsAtPath:path]) path=[[@(__FILE__).stringByDeletingLastPathComponent stringByDeletingLastPathComponent] stringByAppendingPathComponent:@"Resources/analysis-data.js"];
#endif
        NSString *source=[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
        if (source) [contexts[index] evaluateScript:[source stringByAppendingString:@"\nthis.CWQuotaMath=CWAnalysis;"]];
    });
    JSContext *context=contexts[index];
    @synchronized(context) {
        context.exception=nil;
        JSValue *value=[context[@"CWQuotaMath"][name] callWithArguments:arguments];
        return context.exception ? nil : [value toObject];
    }
}
static NSMutableDictionary *CWHistoryTransaction(NSDictionary *storage, NSString *key, BOOL recording) {
    // Published branches stay untouched until the atomic write succeeds.
    NSMutableDictionary *next=[storage mutableCopy], *accounts=[storage[@"accounts"] mutableCopy];
    NSMutableDictionary *profile=[accounts[key] mutableCopy] ?: [@{@"days":@{}} mutableCopy];
    next[@"accounts"]=accounts; accounts[key]=profile;
    if (recording) {
        NSMutableDictionary *days=[NSMutableDictionary dictionary];
        for (NSString *day in profile[@"days"]) days[day]=[profile[@"days"][day] mutableCopy];
        profile[@"days"]=days;
        profile[@"hourlySamples"]=[profile[@"hourlySamples"] mutableCopy] ?: [NSMutableDictionary dictionary];
        if (profile[@"activityDays"]) {
            NSMutableDictionary *activity=[NSMutableDictionary dictionary];
            for (NSString *day in profile[@"activityDays"]) activity[day]=[profile[@"activityDays"][day] mutableCopy];
            profile[@"activityDays"]=activity;
        }
    }
    return next;
}
static BOOL CWObserveQuota(NSMutableDictionary *profile, NSDictionary *usage, NSDate *date, NSError **error) {
    NSDictionary *w=usage[@"long"];
    NSDictionary *q=@{@"at":@(date.timeIntervalSince1970),@"date":CWDateKey(date),@"used":w[@"usedPercent"],@"reset":w[@"resetsAt"],@"duration":w[@"windowDurationMins"],@"limitId":usage[@"limitId"],@"source":@"refresh"};
    if (![profile[@"quotaMathVersion"] isEqual:@2]) {
        profile[@"legacyResetEvents"]=[profile[@"resetEvents"] mutableCopy] ?: [NSMutableDictionary dictionary];
        profile[@"quotaMathVersion"]=@2;
    }
    if ([usage[@"sessionQuotaSamples"] isKindOfClass:NSArray.class]) {
        NSMutableDictionary *samples=[profile[@"sessionQuotaSamples"] mutableCopy] ?: [NSMutableDictionary dictionary];
        profile[@"sessionQuotaSamples"]=samples;
        for (NSDictionary *sample in usage[@"sessionQuotaSamples"]) {
            NSString *identity=[NSString stringWithFormat:@"%@:%@:%@:%@",sample[@"limitId"],sample[@"at"],sample[@"reset"],sample[@"used"]];
            samples[identity]=sample;
        }
    }
    NSMutableArray *recent=[profile[@"recentQuotaSamples"] mutableCopy] ?: [NSMutableArray array];
    if (!recent.count && profile[@"quotaObservation"]) [recent addObject:profile[@"quotaObservation"]];
    [recent addObject:q]; while (recent.count>2) [recent removeObjectAtIndex:0]; profile[@"recentQuotaSamples"]=recent;
    NSMutableDictionary *baselines=[profile[@"quotaBaselines"] mutableCopy] ?: [NSMutableDictionary dictionary];
    profile[@"quotaBaselines"]=baselines;
    NSDate *midnight=[NSCalendar.currentCalendar startOfDayForDate:date];
    for (NSDate *boundary in @[midnight,[NSCalendar.currentCalendar dateByAddingUnit:NSCalendarUnitDay value:1 toDate:midnight options:0]]) {
        double distance=fabs(date.timeIntervalSince1970-boundary.timeIntervalSince1970);
        NSString *day=CWDateKey(boundary); NSDictionary *old=baselines[day];
        if (distance<=600 && (!old || distance<fabs([old[@"at"] doubleValue]-boundary.timeIntervalSince1970))) baselines[day]=q;
    }
    profile[@"quotaObservation"]=q;
    NSArray *events=CWQuotaCalculation(@"resetHistory",@[CWQuotaData(profile,q,date)]);
    if (![events isKindOfClass:NSArray.class]) {
        if (error) *error = CWError(@"重置账本计算失败，请检查应用资源。已保留原历史");
        return NO;
    }
    NSMutableDictionary *saved=[NSMutableDictionary dictionary]; for (NSDictionary *event in events) saved[event[@"id"]]=event;
    profile[@"resetEvents"]=saved;
    return YES;
}

static BOOL CWValidHistory(id data) {
    if (![data isKindOfClass:NSDictionary.class] || ![data[@"version"] isEqual:@1] || ![data[@"accounts"] isKindOfClass:NSDictionary.class]) return NO;
    for (id profile in [data[@"accounts"] allValues]) {
        if (![profile isKindOfClass:NSDictionary.class] || ![profile[@"days"] isKindOfClass:NSDictionary.class]) return NO;
        if (profile[@"tokenSummary"] && ![profile[@"tokenSummary"] isKindOfClass:NSDictionary.class]) return NO;
        for (NSString *field in @[@"hourlySamples",@"sessionQuotaSamples",@"quotaBaselines",@"resetEvents",@"legacyResetEvents"]) {
            NSDictionary *rows = profile[field];
            if (rows && ![rows isKindOfClass:NSDictionary.class]) return NO;
            for (id row in rows.objectEnumerator) {
                if (![row isKindOfClass:NSDictionary.class]) return NO;
                if ([field isEqual:@"quotaBaselines"] && !CWNumber(row[@"at"])) return NO;
            }
        }
        if (profile[@"recentQuotaSamples"] && ![profile[@"recentQuotaSamples"] isKindOfClass:NSArray.class]) return NO;
        for (id row in profile[@"recentQuotaSamples"]) if (![row isKindOfClass:NSDictionary.class]) return NO;
        if (profile[@"quotaObservation"] && ![profile[@"quotaObservation"] isKindOfClass:NSDictionary.class]) return NO;
        if (profile[@"activityDays"] && ![profile[@"activityDays"] isKindOfClass:NSDictionary.class]) return NO;
        for (id rows in [profile[@"activityDays"] allValues]) {
            if (![rows isKindOfClass:NSDictionary.class]) return NO;
            for (id row in [rows allValues]) if (![row isKindOfClass:NSDictionary.class]) return NO;
        }
        if (profile[@"activity"] && (![profile[@"activity"] isKindOfClass:NSDictionary.class] || ![profile[@"activity"][@"threads"] isKindOfClass:NSArray.class])) return NO;
        id sample = profile[@"lastSample"];
        if (sample && (![sample isKindOfClass:NSDictionary.class] || ![sample[@"date"] isKindOfClass:NSString.class] || ![sample[@"limitId"] isKindOfClass:NSString.class] || !CWNumber(sample[@"at"]) || !CWNumber(sample[@"used"]) || !CWNumber(sample[@"duration"]))) return NO;
        id observation=profile[@"quotaObservation"];
        if (observation && (![observation[@"date"] isKindOfClass:NSString.class] || ![observation[@"limitId"] isKindOfClass:NSString.class] || !CWNumber(observation[@"at"]) || !CWNumber(observation[@"used"]) || !CWNumber(observation[@"duration"]))) return NO;
        for (NSString *day in profile[@"days"]) {
            id row = profile[@"days"][day];
            if (![row isKindOfClass:NSDictionary.class] || ![row[@"date"] isEqual:day]) return NO;
            for (NSString *field in @[@"samples",@"observedQuotaPoints",@"tokens",@"firstAt",@"lastAt",@"lastUsedPercent",@"longDurationMins"]) if (row[field] && !CWNumber(row[field])) return NO;
            for (NSString *flag in @[@"quotaChanged",@"gapObserved",@"resetObserved"]) if (row[flag] && ![row[flag] isKindOfClass:NSNumber.class]) return NO;
        }
    } return YES;
}
static void CWRetainActivity(NSMutableDictionary *profile, NSDictionary *activity, NSDate *date) {
    if (!profile[@"activityDays"]) {
        profile[@"activityDays"] = [NSMutableDictionary dictionary]; profile[@"activityHistoryStartedAt"] = @(date.timeIntervalSince1970);
        CWRetainActivity(profile,profile[@"activity"] ?: @{},date);
    }
    for (id task in activity[@"threads"]) {
        if (![task isKindOfClass:NSDictionary.class] || ![task[@"id"] isKindOfClass:NSString.class] || ![task[@"updatedDay"] isKindOfClass:NSString.class]) continue;
        NSString *day = task[@"updatedDay"];
        NSMutableDictionary *records = profile[@"activityDays"][day];
        if (!records) { records = [NSMutableDictionary dictionary]; profile[@"activityDays"][day] = records; }
        NSDictionary *previous = records[task[@"id"]];
        if ([previous[@"updatedAt"] doubleValue] > [task[@"updatedAt"] doubleValue]) continue;
        NSMutableDictionary *row = [task mutableCopy]; row[@"date"] = day;
        row[@"firstObservedAt"] = previous[@"firstObservedAt"] ?: @(date.timeIntervalSince1970); row[@"lastObservedAt"] = @(date.timeIntervalSince1970);
        row[@"inferred"] = previous[@"inferred"] ?: @(![day isEqual:CWDateKey(date)]); records[task[@"id"]] = row;
    }
}
NSString *CWCollectionStatus(NSDictionary *profile, NSDate *now) {
    id saved = profile[@"lastSample"][@"at"]; NSDateFormatter *format = [NSDateFormatter new]; format.dateFormat = @"MM-dd HH:mm";
    NSString *stamp = CWNumber(saved) ? [format stringFromDate:[NSDate dateWithTimeIntervalSince1970:[saved doubleValue]]] : @"尚未保存";
    NSInteger age = MAX(0,(now.timeIntervalSince1970-[saved doubleValue])/60);
    NSString *continuity = CWNumber(saved) && age > 75 ? [NSString stringWithFormat:@"距保存 %ld 分钟，请检查程序是否持续运行",(long)age] : @"每小时保存";
    return [NSString stringWithFormat:@"历史保存：%@ · %@",stamp,continuity];
}
NSDictionary *CWDailyQuotaStatus(NSDictionary *profile, NSDictionary *quota, NSDate *now) {
    return CWQuotaCalculation(@"dailyQuotaStatus",@[CWQuotaData(profile,quota,now),quota ?: @{},CWDateKey(now)]);
}
NSDictionary *CWQuotaGameStatus(NSDictionary *profile, NSDictionary *quota, NSDate *now) {
    return CWQuotaCalculation(@"quotaGameStatus",@[CWQuotaData(profile,quota,now),quota ?: @{},@(now.timeIntervalSince1970)]);
}
@implementation UsageHistory
- (instancetype)initWithPath:(NSString *)path {
    if ((self = [super init])) {
        _path = path;
        NSData *bytes = [NSData dataWithContentsOfFile:path]; NSError *error;
        id data = bytes ? [NSJSONSerialization JSONObjectWithData:bytes options:NSJSONReadingMutableContainers error:&error] : nil;
        if (bytes && !CWValidHistory(data)) _loadError = CWError(@"历史文件格式无效，已保留原文件；请备份后移走该文件再重试");
        if (!bytes && [NSFileManager.defaultManager fileExistsAtPath:path]) _loadError = CWError(@"历史文件无法读取，已停止写入");
        _storage = data && !_loadError ? data : [@{@"version":@1,@"accounts":[NSMutableDictionary dictionary]} mutableCopy];
    } return self;
}
- (NSDictionary *)data { return self.storage; }
- (BOOL)isRecordDueAt:(NSDate *)date account:(NSString *)key {
    NSDictionary *profile = self.storage[@"accounts"][key ?: @""];
    return !profile[@"hourlySamples"] || !profile[@"lastSample"] || date.timeIntervalSince1970 - [profile[@"lastSample"][@"at"] doubleValue] >= 3600;
}
- (NSArray *)rowsForAccount:(NSString *)key {
    NSDictionary *days = self.storage[@"accounts"][key ?: @""][@"days"];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *date in [[days allKeys] sortedArrayUsingSelector:@selector(compare:)].reverseObjectEnumerator) [rows addObject:days[date]];
    return rows;
}
- (BOOL)recordUsage:(NSDictionary *)usage at:(NSDate *)date error:(NSError **)error {
    if (self.loadError) { if (error) *error = self.loadError; return NO; }
    NSString *key = usage[@"accountKey"]; if (!key) { if (error) *error = CWError(usage[@"historyError"] ?: @"无法识别账户，未保存历史"); return NO; }
    NSMutableDictionary *next = CWHistoryTransaction(self.storage,key,YES);
    NSMutableDictionary *profile = next[@"accounts"][key];
    if (!CWObserveQuota(profile,usage,date,error)) return NO;
    NSMutableDictionary *days = profile[@"days"];
    NSString *day = CWDateKey(date); NSDictionary *window = usage[@"long"]; double used = [window[@"usedPercent"] doubleValue];
    NSMutableDictionary *row = days[day];
    if (!row) { row = [@{@"date":day,@"observedQuotaPoints":@0,@"samples":@0,@"partial":@YES} mutableCopy]; days[day] = row; }
    if (!row[@"firstAt"]) { row[@"firstAt"] = @(date.timeIntervalSince1970); row[@"firstUsedPercent"] = @(used); row[@"firstReset"] = window[@"resetsAt"]; }
    row[@"lastAt"] = @(date.timeIntervalSince1970); row[@"lastUsedPercent"] = @(used);
    row[@"lastReset"] = window[@"resetsAt"];
    row[@"longDurationMins"] = window[@"windowDurationMins"]; row[@"limitId"] = usage[@"limitId"];
    row[@"samples"] = @([row[@"samples"] integerValue] + 1);
    if (usage[@"short"]) row[@"shortUsedPercent"] = usage[@"short"][@"usedPercent"];
    else [row removeObjectForKey:@"shortUsedPercent"];
    profile[@"lastSample"] = @{@"date":day,@"at":@(date.timeIntervalSince1970),@"used":@(used),@"reset":window[@"resetsAt"],@"duration":window[@"windowDurationMins"],@"limitId":usage[@"limitId"]};
    NSMutableDictionary *hourly = profile[@"hourlySamples"];
    NSString *hour = [NSString stringWithFormat:@"%.0f",floor(date.timeIntervalSince1970/3600)];
    NSMutableDictionary *sample = [profile[@"lastSample"] mutableCopy];
    if (usage[@"short"]) sample[@"shortUsedPercent"] = usage[@"short"][@"usedPercent"];
    hourly[hour] = sample;
    NSDictionary *mathData=@{@"hourlySamples":hourly.allValues};
    NSDictionary *growths=CWQuotaCalculation(@"samplingGrowthByDay",@[mathData,days.allKeys]);
    if (![growths isKindOfClass:NSDictionary.class]) {
        if (error) *error = CWError(@"采样增长计算失败，已保留原历史");
        return NO;
    }
    for (NSMutableDictionary *savedDay in days.allValues) if (savedDay[@"samples"]) {
        NSDictionary *growth=growths[savedDay[@"date"]];
        BOOL changed = [savedDay[@"quotaChanged"] boolValue] || [growth[@"incompatible"] boolValue];
        if (!changed && [growth[@"points"] isKindOfClass:NSNumber.class]) savedDay[@"observedQuotaPoints"]=growth[@"points"];
        else [savedDay removeObjectForKey:@"observedQuotaPoints"];
        savedDay[@"quotaChanged"]=@(changed);
    }

    CWRetainActivity(profile,usage[@"activity"] ?: @{},date);
    if ([usage[@"activity"] isKindOfClass:NSDictionary.class]) profile[@"activity"] = usage[@"activity"];
    NSDictionary *tokens = usage[@"tokens"];
    if (tokens) profile[@"tokensCheckedAt"] = @(date.timeIntervalSince1970);
    if ([tokens[@"summary"] isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *summary = [profile[@"tokenSummary"] mutableCopy] ?: [NSMutableDictionary dictionary];
        for (NSString *metric in tokens[@"summary"]) if (CWNumber(tokens[@"summary"][metric])) summary[metric] = tokens[@"summary"][metric];
        if (summary.count) profile[@"tokenSummary"] = summary;
    }
    if ([tokens[@"dailyUsageBuckets"] isKindOfClass:NSArray.class]) {
        for (id bucket in tokens[@"dailyUsageBuckets"]) {
            if (![bucket isKindOfClass:NSDictionary.class] || ![bucket[@"startDate"] isKindOfClass:NSString.class] || !CWNumber(bucket[@"tokens"])) continue;
            NSString *tokenDay = bucket[@"startDate"];
            NSDate *parsed = [CWDayFormatter() dateFromString:tokenDay]; if (!parsed || ![CWDateKey(parsed) isEqual:tokenDay] || [bucket[@"tokens"] doubleValue] < 0) continue;
            NSMutableDictionary *target = days[tokenDay];
            if (!target) { target = [@{@"date":tokenDay} mutableCopy]; days[tokenDay] = target; }
            target[@"tokens"] = bucket[@"tokens"]; target[@"tokensUpdatedAt"] = @(date.timeIntervalSince1970);
        }
    }
    NSString *parent = self.path.stringByDeletingLastPathComponent;
    if (![NSFileManager.defaultManager createDirectoryAtPath:parent withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSData *bytes = [NSJSONSerialization dataWithJSONObject:next options:0 error:error];
    if (!bytes || ![bytes writeToFile:self.path options:NSDataWritingAtomic error:error]) return NO;
    self.storage = next; return YES;
}
- (BOOL)observeUsage:(NSDictionary *)usage at:(NSDate *)date error:(NSError **)error {
    if (self.loadError) { if(error) *error=self.loadError; return NO; }
    NSString *key=usage[@"accountKey"]; if (!key) { if(error) *error=CWError(@"无法识别账户，未保存重置观察"); return NO; }
    NSMutableDictionary *next=CWHistoryTransaction(self.storage,key,NO);
    NSMutableDictionary *profile=next[@"accounts"][key];
    if (!CWObserveQuota(profile,usage,date,error)) return NO;
    if (![NSFileManager.defaultManager createDirectoryAtPath:self.path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSData *bytes=[NSJSONSerialization dataWithJSONObject:next options:0 error:error];
    if (!bytes || ![bytes writeToFile:self.path options:NSDataWritingAtomic error:error]) return NO;
    self.storage=next; return YES;
}
- (NSString *)CSVForAccount:(NSString *)key {
    NSMutableString *csv = [NSMutableString stringWithString:@"日期,采样增长百分点（非全天用量）,周期分钟,末次重置后累计已用百分比,短周期已用百分比,服务端每日tokens,额度采样次数,额度记录说明\r\n"];
    for (NSDictionary *r in [self rowsForAccount:key]) {
        NSString *points = r[@"observedQuotaPoints"] ? [NSString stringWithFormat:@"%.2f",[r[@"observedQuotaPoints"] doubleValue]] : @"";
        [csv appendFormat:@"%@,%@,%@,%@,%@,%@,%@,%@\r\n", r[@"date"],points,r[@"longDurationMins"] ?: @"",r[@"lastUsedPercent"] ?: @"",r[@"shortUsedPercent"] ?: @"",r[@"tokens"] ?: @"",r[@"samples"] ?: @"",[r[@"quotaChanged"] boolValue] ? @"周期有变仅记录快照" : r[@"samples"] ? @"部分记录（采样下限）" : @"无额度采样"];
    } return csv;
}
@end
