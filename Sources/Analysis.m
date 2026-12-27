#import "Analysis.h"
#import "Usage.h"
#include <string.h>

BOOL CWWriteAnalysis(NSDictionary *profile, NSString *resources, NSString *path, NSError **error) {
    if (!profile) {
        if (error) *error = [NSError errorWithDomain:@"CodexWeekly" code:1 userInfo:@{NSLocalizedDescriptionKey:@"当前账户还没有保存记录，请等候首次成功采集"}];
        return NO;
    }
    NSDate *generated = NSDate.date;
    NSMutableArray *workRecords = [NSMutableArray array]; for (NSDictionary *records in [profile[@"activityDays"] allValues]) [workRecords addObjectsFromArray:records.allValues];
    NSDictionary *payload = @{@"days":[profile[@"days"] allValues] ?: @[],@"hourlySamples":[profile[@"hourlySamples"] allValues] ?: @[],@"summary":profile[@"tokenSummary"] ?: @{},@"activity":profile[@"activity"] ?: @{},@"workRecords":workRecords,@"activityHistoryStartedAt":profile[@"activityHistoryStartedAt"] ?: NSNull.null,@"tokensCheckedAt":profile[@"tokensCheckedAt"] ?: NSNull.null,@"lastSavedAt":profile[@"lastSample"][@"at"] ?: NSNull.null,@"generatedAt":@(generated.timeIntervalSince1970),@"today":CWDateKey(generated)};
    NSMutableDictionary *withQuota = [payload mutableCopy]; withQuota[@"currentQuota"] = profile[@"currentQuota"] ?: profile[@"quotaObservation"] ?: profile[@"lastSample"] ?: NSNull.null;
    withQuota[@"resetEvents"]=[profile[@"resetEvents"] allValues] ?: @[];
    withQuota[@"legacyResetEvents"]=[profile[@"legacyResetEvents"] allValues] ?: @[];
    withQuota[@"sessionQuotaSamples"]=[profile[@"sessionQuotaSamples"] allValues] ?: @[];
    withQuota[@"quotaBaselines"]=[profile[@"quotaBaselines"] allValues] ?: @[];
    withQuota[@"recentQuotaSamples"]=profile[@"recentQuotaSamples"] ?: @[];
    return CWWriteAnalysisSnapshot(withQuota,resources,path,error);
}

BOOL CWWriteAnalysisSnapshot(NSDictionary *payload, NSString *resources, NSString *path, NSError **error) {
    NSString *html = [NSString stringWithContentsOfFile:[resources stringByAppendingPathComponent:@"analysis.html"] encoding:NSUTF8StringEncoding error:error];
    NSString *dataJS = [NSString stringWithContentsOfFile:[resources stringByAppendingPathComponent:@"analysis-data.js"] encoding:NSUTF8StringEncoding error:error];
    NSString *uiJS = [NSString stringWithContentsOfFile:[resources stringByAppendingPathComponent:@"analysis-ui.js"] encoding:NSUTF8StringEncoding error:error];
    NSData *cover = [NSData dataWithContentsOfFile:[resources stringByAppendingPathComponent:@"analysis-cover.jpg"] options:0 error:error];
    if (!html || !dataJS || !uiJS || !cover) return NO;
    NSData *json = [NSJSONSerialization dataWithJSONObject:payload options:0 error:error]; if (!json) return NO;
    html = [html stringByReplacingOccurrencesOfString:@"__CW_DATA_JS__" withString:dataJS];
    html = [html stringByReplacingOccurrencesOfString:@"__CW_UI_JS__" withString:uiJS];
    html = [html stringByReplacingOccurrencesOfString:@"__CW_COVER__" withString:[cover base64EncodedStringWithOptions:0]];
    NSArray<NSString *> *parts=[html componentsSeparatedByString:@"__CW_DATA__"];
    if (parts.count!=2) {
        if (error) *error=[NSError errorWithDomain:@"CodexWeekly" code:1 userInfo:@{NSLocalizedDescriptionKey:@"分析页的数据位置无效，请检查资源文件"}];
        return NO;
    }
    // Keep large histories in UTF-8. A literal '<' must never let a task
    // title close the embedded JSON script, even when it is next to CJK text.
    NSMutableData *page=[NSMutableData dataWithCapacity:json.length+html.length];
    [page appendData:[parts.firstObject dataUsingEncoding:NSUTF8StringEncoding]];
    const char *cursor=json.bytes, *end=cursor+json.length, *match;
    while ((match=memchr(cursor,'<',end-cursor))) {
        [page appendBytes:cursor length:match-cursor];
        [page appendBytes:"\\u003c" length:6];
        cursor=match+1;
    }
    [page appendBytes:cursor length:end-cursor];
    [page appendData:[parts.lastObject dataUsingEncoding:NSUTF8StringEncoding]];
    if (![NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    return [page writeToFile:path options:NSDataWritingAtomic error:error];
}
