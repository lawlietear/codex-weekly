#import "Analysis.h"
#import "Usage.h"

BOOL CWWriteAnalysis(NSDictionary *profile, NSString *resources, NSString *path, NSError **error) {
    if (!profile) {
        if (error) *error = [NSError errorWithDomain:@"CodexWeekly" code:1 userInfo:@{NSLocalizedDescriptionKey:@"当前账户还没有保存记录，请等候首次成功采集"}];
        return NO;
    }
    NSString *html = [NSString stringWithContentsOfFile:[resources stringByAppendingPathComponent:@"analysis.html"] encoding:NSUTF8StringEncoding error:error];
    NSString *dataJS = [NSString stringWithContentsOfFile:[resources stringByAppendingPathComponent:@"analysis-data.js"] encoding:NSUTF8StringEncoding error:error];
    NSString *uiJS = [NSString stringWithContentsOfFile:[resources stringByAppendingPathComponent:@"analysis-ui.js"] encoding:NSUTF8StringEncoding error:error];
    NSData *cover = [NSData dataWithContentsOfFile:[resources stringByAppendingPathComponent:@"analysis-cover.jpg"] options:0 error:error];
    if (!html || !dataJS || !uiJS || !cover) return NO;
    NSMutableArray *workRecords = [NSMutableArray array]; for (NSDictionary *records in [profile[@"activityDays"] allValues]) [workRecords addObjectsFromArray:records.allValues];
    NSDictionary *payload = @{@"days":[profile[@"days"] allValues] ?: @[],@"hourlySamples":[profile[@"hourlySamples"] allValues] ?: @[],@"summary":profile[@"tokenSummary"] ?: @{},@"activity":profile[@"activity"] ?: @{},@"workRecords":workRecords,@"activityHistoryStartedAt":profile[@"activityHistoryStartedAt"] ?: NSNull.null,@"tokensCheckedAt":profile[@"tokensCheckedAt"] ?: NSNull.null,@"lastSavedAt":profile[@"lastSample"][@"at"] ?: NSNull.null,@"generatedAt":@(NSDate.date.timeIntervalSince1970),@"today":CWDateKey(NSDate.date)};
    NSMutableDictionary *withQuota = [payload mutableCopy]; withQuota[@"currentQuota"] = profile[@"currentQuota"] ?: profile[@"quotaObservation"] ?: profile[@"lastSample"] ?: NSNull.null;
    withQuota[@"resetEvents"]=[profile[@"resetEvents"] allValues] ?: @[];
    withQuota[@"legacyResetEvents"]=[profile[@"legacyResetEvents"] allValues] ?: @[];
    withQuota[@"sessionQuotaSamples"]=[profile[@"sessionQuotaSamples"] allValues] ?: @[];
    withQuota[@"quotaBaselines"]=[profile[@"quotaBaselines"] allValues] ?: @[];
    withQuota[@"recentQuotaSamples"]=profile[@"recentQuotaSamples"] ?: @[];
    NSData *json = [NSJSONSerialization dataWithJSONObject:withQuota options:0 error:error]; if (!json) return NO;
    NSString *escaped = [[[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding] stringByReplacingOccurrencesOfString:@"<" withString:@"\\u003c"];
    // Titles are untrusted text: prevent closing the embedded JSON script element.
    html = [html stringByReplacingOccurrencesOfString:@"__CW_DATA_JS__" withString:dataJS];
    html = [html stringByReplacingOccurrencesOfString:@"__CW_UI_JS__" withString:uiJS];
    html = [html stringByReplacingOccurrencesOfString:@"__CW_COVER__" withString:[cover base64EncodedStringWithOptions:0]];
    html = [html stringByReplacingOccurrencesOfString:@"__CW_DATA__" withString:escaped];
    if (![NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    return [html writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:error];
}
