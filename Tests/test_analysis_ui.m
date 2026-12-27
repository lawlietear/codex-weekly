#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>
#import "../Sources/Analysis.h"

@interface UIProbe : NSObject <WKNavigationDelegate>
@property(nonatomic) BOOL loaded;
@property(nonatomic) NSError *error;
@end
@implementation UIProbe
- (void)webView:(WKWebView *)view didFinishNavigation:(WKNavigation *)navigation { self.loaded = YES; }
- (void)webView:(WKWebView *)view didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error { self.error = error; self.loaded = YES; }
@end
static void Until(BOOL (^finished)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:15];
    while (!finished() && deadline.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
}
static id Evaluate(WKWebView *view, NSString *code) {
    __block BOOL done = NO; __block id value; __block NSError *error;
    [view evaluateJavaScript:code completionHandler:^(id result,NSError *failure) { value=result; error=failure; done=YES; }]; Until(^BOOL { return done; });
    if (!done || error) { fprintf(stderr,"JavaScript failure: %s\n",error.localizedDescription.UTF8String ?: "timeout"); exit(1); } return value;
}
static void Check(BOOL ok, NSString *name) { if (!ok) { fprintf(stderr,"FAIL: %s\n",name.UTF8String); exit(1); } printf("PASS: %s\n",name.UTF8String); }
static void Snapshot(WKWebView *view, NSString *path) {
    __block BOOL done = NO; __block NSError *error;
    WKSnapshotConfiguration *config = [WKSnapshotConfiguration new]; config.rect = view.bounds;
    [view takeSnapshotWithConfiguration:config completionHandler:^(NSImage *image,NSError *failure) {
        error = failure;
        NSBitmapImageRep *bitmap = [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
        if (bitmap) [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
        done = YES;
    }]; Until(^BOOL { return done; });
    Check(done && !error && [NSFileManager.defaultManager fileExistsAtPath:path],@"offscreen HTML snapshot rendered");
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        if (argc != 3 && argc != 5) return 2; [NSApplication sharedApplication];
        NSString *report = [NSString stringWithUTF8String:argv[1]], *output = [NSString stringWithUTF8String:argv[2]];
        // The default frozen file supplies data only. An explicit HTML path is tested as exported.
        if (argc == 5) {
            NSString *snapshot=[NSString stringWithContentsOfFile:report encoding:NSUTF8StringEncoding error:nil];
            NSRange marker=[snapshot rangeOfString:@"<script type=\"application/json\" id=\"usage-data\">"];
            Check(snapshot && marker.location!=NSNotFound,@"default snapshot provides an embedded payload");
            NSRange end=[snapshot rangeOfString:@"</script>" options:0 range:NSMakeRange(NSMaxRange(marker),snapshot.length-NSMaxRange(marker))];
            Check(end.location!=NSNotFound,@"embedded payload is complete");
            NSString *json=[snapshot substringWithRange:NSMakeRange(NSMaxRange(marker),end.location-NSMaxRange(marker))];
            NSDictionary *payload=[NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
            report=@(argv[4]);
            Check([payload isKindOfClass:NSDictionary.class] && CWWriteAnalysisSnapshot(payload,@(argv[3]),report,nil),@"current resources render frozen data without modifying the source report");
        }
        [NSFileManager.defaultManager createDirectoryAtPath:output withIntermediateDirectories:YES attributes:nil error:nil];
        NSWindow *host = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,1400,950) styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
        WKWebViewConfiguration *config = [WKWebViewConfiguration new];
        config.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
        [config.userContentController addUserScript:[[WKUserScript alloc] initWithSource:@"window.__cwErrors=[]; window.addEventListener('error',e=>window.__cwErrors.push(e.message));" injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES]];
        WKWebView *view = [[WKWebView alloc] initWithFrame:host.contentView.bounds configuration:config]; view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable; [host.contentView addSubview:view];
        UIProbe *probe = [UIProbe new]; view.navigationDelegate=probe;
        NSURL *url = [NSURL fileURLWithPath:report]; [view loadFileURL:url allowingReadAccessToURL:url.URLByDeletingLastPathComponent]; Until(^BOOL { return probe.loaded; });
        Check(probe.loaded && !probe.error,@"local standalone HTML loads without a server");
        Check([[Evaluate(view,@"document.querySelector('#total').textContent !== '—' && window.__cwErrors.length === 0") description] isEqual:@"1"],@"real token data renders without JavaScript errors");
        Check([Evaluate(view,@"document.documentElement.scrollWidth <= innerWidth+1") boolValue],@"desktop layout has no horizontal overflow");
        Check([Evaluate(view,@"document.querySelector('#weekQuota').textContent.startsWith('至少 ') && document.querySelector('#monthQuota').textContent.startsWith('至少 ') && document.querySelector('#weekQuotaNote').textContent.includes('部分记录')") boolValue],@"real weekly and monthly allowance totals show recorded lower bounds");
        Check([Evaluate(view,@"document.querySelector('#weekExcess').textContent!=='—' && document.querySelector('#monthExcess').textContent!=='—' && document.querySelector('#weekExcessNote').textContent.includes('× (100÷7)% =') && document.querySelector('#monthExcessNote').textContent.includes('× (100÷7)% =')") boolValue],@"weekly and monthly cumulative differences render their natural-day reference formulas");
        Check([Evaluate(view,@"document.querySelector('#usedQuota').textContent !== '—' && Number(document.querySelector('#usedQuota').textContent.replace('%',''))+Number(document.querySelector('#remainingQuota').textContent.replace('%',''))===100 && document.querySelector('#quotaNote').textContent.includes('非全天用量')") boolValue],@"primary cumulative quota is complementary to remaining and separate from sample growth");
        Check([Evaluate(view,@"[...document.querySelectorAll('.value')].every(e=>e.scrollWidth<=e.clientWidth+1)") boolValue],@"desktop metric numbers fit on one line");
        [host setContentSize:NSMakeSize(1400,500)];
        Until(^BOOL { return [Evaluate(view,@"innerHeight===500") boolValue]; });
        Evaluate(view,@"document.querySelector('[aria-label=\"周月累计额度\"]').scrollIntoView({block:'start'}); true");
        Snapshot(view,[output stringByAppendingPathComponent:@"cumulative-wide.png"]);
        [host setContentSize:NSMakeSize(1400,950)];
        Until(^BOOL { return [Evaluate(view,@"innerHeight===950") boolValue]; });
        Evaluate(view,@"window.scrollTo(0,0); true");
        Snapshot(view,[output stringByAppendingPathComponent:@"desktop.png"]);
        Check([Evaluate(view,@"document.querySelector('#gameArt svg') && document.querySelector('#gameDaily').textContent.length>0 && document.querySelector('#quota-game').textContent.includes('假设') && window.__cwErrors.length===0") boolValue],@"real quota renders the SVG supply station with explicit simulation scope");
        Evaluate(view,@"document.querySelector('#quota-game').scrollIntoView({block:'start'})");
        Snapshot(view,[output stringByAppendingPathComponent:@"quota-game-desktop.png"]);
        Evaluate(view,@"window.__gameURL=URL.createObjectURL; window.__gameClick=HTMLAnchorElement.prototype.click; URL.createObjectURL=b=>{window.__gameBlob=b;return 'blob:game-test'};HTMLAnchorElement.prototype.click=function(){window.__gameDownload=this.download};document.querySelector('#downloadGame').click();window.__gameBlob.text().then(t=>window.__gameSVG=t); true");
        Until(^BOOL { return [Evaluate(view,@"typeof window.__gameSVG==='string'") boolValue]; });
        Check([Evaluate(view,@"window.__gameDownload.endsWith('.svg') && !new DOMParser().parseFromString(window.__gameSVG,'image/svg+xml').querySelector('parsererror') && !['<script','usage-data','PRIVATE_PATH','PRIVATE_TITLE','codex://'].some(s=>window.__gameSVG.includes(s))") boolValue],@"download is a standalone valid SVG without task data or scripts");
        NSString *gameSVG = Evaluate(view,@"window.__gameSVG"), *gamePath=[output stringByAppendingPathComponent:@"quota-supply.svg"];
        [gameSVG writeToFile:gamePath atomically:YES encoding:NSUTF8StringEncoding error:nil];
        Evaluate(view,@"URL.createObjectURL=window.__gameURL;HTMLAnchorElement.prototype.click=window.__gameClick;document.querySelector('header').scrollIntoView(); true");

        Check([Evaluate(view,@"document.querySelector('[data-mode=week]').click(); document.querySelector('#chartTitle').textContent === '每周 token 趋势'") boolValue],@"weekly tab updates chart and table");
        Check([Evaluate(view,@"document.querySelector('[data-mode=month]').click(); document.querySelector('#range').value='all'; document.querySelector('#range').dispatchEvent(new Event('change')); (()=>{const index=s=>Number(s.slice(0,4))*12+Number(s.slice(5,7));return document.querySelector('#chartTitle').textContent==='每月 token 趋势' && document.querySelectorAll('#chart rect').length===index(document.querySelector('#end').value)-index(document.querySelector('#start').value)+1})()") boolValue],@"monthly view includes every calendar month in the selected history");
        Check([Evaluate(view,@"document.querySelector('#search').value='__no_matching_task_zz__'; document.querySelector('#search').dispatchEvent(new Event('input')); document.querySelectorAll('.task').length === 0 && document.querySelector('#tasks').textContent.includes('没有匹配')") boolValue],@"work search handles an empty result");
        Check([Evaluate(view,@"document.querySelector('#start').value=CWAnalysis.addDays(document.querySelector('#end').value,1); document.querySelector('#start').dispatchEvent(new Event('change')); !document.querySelector('#rangeError').hidden && document.querySelector('#export').disabled && document.querySelector('#openReport').disabled") boolValue],@"invalid date range blocks exporting misleading old totals");
        Evaluate(view,@"document.querySelector('#search').value=''; document.querySelector('#search').dispatchEvent(new Event('input')); document.querySelector('[data-mode=day]').click(); document.querySelector('#range').value='30'; document.querySelector('#range').dispatchEvent(new Event('change'));");
        Check([Evaluate(view,@"(()=>{const b=document.querySelector('#chart rect');b.focus();b.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true}));return !document.querySelector('#clearSelection').hidden && b.isConnected && document.activeElement===b && b.getAttribute('aria-pressed')==='true'})()") boolValue],@"keyboard drill-down preserves focus on the selected bar");
        Evaluate(view,@"document.querySelector('#clearSelection').click()");
        [host setContentSize:NSMakeSize(390,900)];
        // Allow WebKit to perform its own layout; no desktop UI or screen capture is involved.
        __block BOOL narrow = NO; NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:3];
        while (!narrow && deadline.timeIntervalSinceNow > 0) { narrow = [Evaluate(view,@"innerWidth === 390") boolValue]; [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.05]]; }
        Check(narrow && [Evaluate(view,@"document.documentElement.scrollWidth <= innerWidth+1") boolValue],@"mobile layout has no horizontal overflow");
        Check([Evaluate(view,@"(()=>{const w=document.querySelector('#weekExcess').parentElement.getBoundingClientRect(),m=document.querySelector('#monthExcess').parentElement.getBoundingClientRect(),wn=document.querySelector('#weekExcessNote').getBoundingClientRect(),mn=document.querySelector('#monthExcessNote').getBoundingClientRect();return w.bottom<=m.top+1 && wn.right<=innerWidth && mn.right<=innerWidth;})()") boolValue],@"weekly and monthly difference formulas stack without overlap in the narrow layout");
        [host setContentSize:NSMakeSize(390,800)];
        Until(^BOOL { return [Evaluate(view,@"innerWidth===390 && innerHeight===800") boolValue]; });
        Evaluate(view,@"document.querySelector('[aria-label=\"周月累计额度\"]').scrollIntoView({block:'start'}); true");
        Snapshot(view,[output stringByAppendingPathComponent:@"cumulative-narrow.png"]);
        [host setContentSize:NSMakeSize(390,900)];
        Until(^BOOL { return [Evaluate(view,@"innerWidth===390 && innerHeight===900") boolValue]; });
        Evaluate(view,@"window.scrollTo(0,0); true");
        fprintf(stdout,"Mobile sizing: %s\n",[Evaluate(view,@"JSON.stringify({numbers:[...document.querySelectorAll('.value')].map(e=>({width:e.clientWidth,content:e.scrollWidth,font:getComputedStyle(e).fontSize})),chart:document.querySelector('#chart svg').viewBox.baseVal.width})") UTF8String]);
        Check([Evaluate(view,@"[...document.querySelectorAll('.value')].every(e=>e.scrollWidth<=e.clientWidth+1) && document.querySelector('#chart svg').viewBox.baseVal.width < 400") boolValue],@"mobile metric numbers and chart labels use readable sizing");
        Snapshot(view,[output stringByAppendingPathComponent:@"mobile.png"]);
        Evaluate(view,@"document.querySelector('#quota-game').scrollIntoView({block:'start'})");
        Until(^BOOL { return [Evaluate(view,@"document.querySelector('#gameArt svg').viewBox.baseVal.width===390") boolValue]; });
        Check([Evaluate(view,@"document.querySelector('#gameArt svg').viewBox.baseVal.width===390 && document.querySelector('#gameSpriteStamp').getAttribute('opacity')==='0'") boolValue],@"narrow SVG reflows the estimate below the artifact without decorative text overlap");
        Check([Evaluate(view,@"document.querySelector('#quota-game').scrollWidth<=document.querySelector('#quota-game').clientWidth+1 && document.querySelector('#gameArt svg').getBoundingClientRect().width<390") boolValue],@"SVG game and formula controls fit a narrow screen");
        Snapshot(view,[output stringByAppendingPathComponent:@"quota-game-mobile.png"]);

        NSDictionary *metrics = Evaluate(view,@"({total:document.querySelector('#total').textContent,average:document.querySelector('#average').textContent,peak:document.querySelector('#peak').textContent,coverage:document.querySelector('#coverage').textContent,errors:window.__cwErrors})");
        NSData *data = [NSJSONSerialization dataWithJSONObject:metrics options:NSJSONWritingPrettyPrinted error:nil]; [data writeToFile:[output stringByAppendingPathComponent:@"metrics.json"] atomically:YES];
        [host setContentSize:NSMakeSize(1400,950)];
        Evaluate(view,@"document.querySelector('#tasks').scrollIntoView({block:'start'})");
        Snapshot(view,[output stringByAppendingPathComponent:@"work-records.png"]);
        // Deterministic observations exercise daily retention, missing data and private report exports.
        NSMutableDictionary *fixture = [NSMutableDictionary dictionary];
        NSString *source = [NSString stringWithContentsOfFile:report encoding:NSUTF8StringEncoding error:nil];
        NSRange jsonStart = [source rangeOfString:@"<script type=\"application/json\" id=\"usage-data\">"];
        NSRange jsonEnd = [source rangeOfString:@"</script>" options:0 range:NSMakeRange(NSMaxRange(jsonStart),source.length-NSMaxRange(jsonStart))];
        NSString *today = @"2026-10-13";
        NSDateFormatter *ledgerDates=[NSDateFormatter new]; ledgerDates.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]; ledgerDates.dateFormat=@"yyyy-MM-dd HH:mm:ss";
        NSTimeInterval now=[ledgerDates dateFromString:[today stringByAppendingString:@" 12:00:00"]].timeIntervalSince1970;
        fixture[@"today"] = today; fixture[@"generatedAt"] = @(now); fixture[@"lastSavedAt"] = @(now-4800); fixture[@"tokensCheckedAt"] = @(now-4800); fixture[@"activityHistoryStartedAt"] = @(now-86400);
        double ledgerFixtureAt=[ledgerDates dateFromString:[today stringByAppendingString:@" 10:00:00"]].timeIntervalSince1970;
        fixture[@"resetEvents"] = @[
            @{@"id":@"first",@"at":@(ledgerFixtureAt),@"observedAt":@(ledgerFixtureAt+300),@"afterUsed":@2,@"date":today,@"limitId":@"codex",@"kind":@"early",@"beforeUsed":@90,@"elapsedDays":@1,@"netPoints":@(90-100.0/7),@"netUpper":@(100-100.0/7)},
            @{@"id":@"loss",@"at":@(ledgerFixtureAt+100),@"observedAt":@(ledgerFixtureAt+400),@"afterUsed":@0,@"date":today,@"limitId":@"codex",@"kind":@"early",@"beforeUsed":@90,@"elapsedDays":@7,@"netPoints":@(-10),@"netUpper":@0},
            @{@"id":@"unknown",@"at":@(ledgerFixtureAt+200),@"date":today,@"limitId":@"codex",@"kind":@"early",@"beforeUsed":@10,@"elapsedDays":NSNull.null,@"netPoints":NSNull.null,@"netUpper":NSNull.null}
        ];
        fixture[@"summary"] = @{@"lifetimeTokens":@9182345678};
        NSTimeInterval (^localAt)(NSString *) = ^NSTimeInterval(NSString *value) { return [ledgerDates dateFromString:value].timeIntervalSince1970; };
        double cycle0Start=localAt(@"2026-10-01 10:00:00"), cycle1Start=localAt(@"2026-10-02 10:00:00");
        double cycle2Start=localAt(@"2026-10-09 10:00:00"), cycle3Start=localAt(@"2026-10-13 10:00:00");
        fixture[@"hourlySamples"] = @[
            @{@"at":@(cycle0Start+300),@"date":@"2026-10-01",@"used":@10,@"reset":@(cycle0Start+7*86400),@"duration":@10080,@"limitId":@"codex"},
            @{@"at":@(cycle1Start-300),@"date":@"2026-10-02",@"used":@90,@"reset":@(cycle0Start+7*86400),@"duration":@10080,@"limitId":@"codex"},
            @{@"at":@(cycle1Start+300),@"date":@"2026-10-02",@"used":@2,@"reset":@(cycle1Start+7*86400),@"duration":@10080,@"limitId":@"codex"},
            @{@"at":@(cycle2Start-300),@"date":@"2026-10-09",@"used":@90,@"reset":@(cycle1Start+7*86400),@"duration":@10080,@"limitId":@"codex"},
            @{@"at":@(cycle2Start+300),@"date":@"2026-10-09",@"used":@0,@"reset":@(cycle2Start+7*86400),@"duration":@10080,@"limitId":@"codex"},
            @{@"at":@(localAt(@"2026-10-13 07:00:00")),@"date":@"2026-10-13",@"used":@10,@"reset":@(cycle2Start+7*86400),@"duration":@10080,@"limitId":@"codex"},
            @{@"at":@(cycle3Start+300),@"date":@"2026-10-13",@"used":@10,@"reset":@(cycle3Start+7*86400),@"duration":@10080,@"limitId":@"codex"}
        ];
        fixture[@"currentQuota"] = @{@"at":@(now),@"date":today,@"used":@31,@"duration":@10080,@"source":@"refresh"};
        NSDateFormatter *dates = [NSDateFormatter new]; dates.dateFormat = @"yyyy-MM-dd"; dates.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0]; dates.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        NSDate *anchor = [dates dateFromString:today]; NSMutableArray *daily = [NSMutableArray array];
        for (NSInteger n=1;n<=40;n++) [daily addObject:@{@"date":[dates stringFromDate:[anchor dateByAddingTimeInterval:-n*86400]],@"tokens":@(n<3 ? 4000 : 1000)}];
        fixture[@"days"] = daily; NSMutableArray *work = [NSMutableArray array];
        NSString *previousDay = [dates stringFromDate:[anchor dateByAddingTimeInterval:-86400]];
        [work addObject:@{@"id":@"THREAD_PRIVATE_unique",@"date":previousDay,@"title":@"PRIVATE_TITLE_earlier",@"cwd":@"/PRIVATE_PATH/work",@"project":@"PRIVATE_PROJECT",@"updatedDay":previousDay,@"updatedAt":@(now-86400),@"firstObservedAt":@(now-86400),@"inferred":@NO}];
        for (NSInteger n=0;n<13;n++) [work addObject:@{@"id":[NSString stringWithFormat:@"THREAD_PRIVATE_%ld",(long)n],@"date":today,@"title":[NSString stringWithFormat:@"PRIVATE_TITLE_%ld </script>",(long)n],@"cwd":@"/PRIVATE_PATH/work",@"project":@"PRIVATE_PROJECT",@"updatedDay":today,@"updatedAt":@(now),@"firstObservedAt":@(now),@"inferred":@NO}];
        fixture[@"workRecords"] = work; fixture[@"activity"] = @{@"threads":work,@"updatedAt":@(now)};
        NSString *json = [[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:fixture options:0 error:nil] encoding:NSUTF8StringEncoding] stringByReplacingOccurrencesOfString:@"<" withString:@"\\u003c"];
        NSString *fixtureHTML = [source stringByReplacingCharactersInRange:NSMakeRange(NSMaxRange(jsonStart),jsonEnd.location-NSMaxRange(jsonStart)) withString:json];
        fixtureHTML=[fixtureHTML stringByReplacingOccurrencesOfString:@"Date.now()/1000" withString:[fixture[@"generatedAt"] description]];
        probe.loaded = NO; probe.error=nil; [host setContentSize:NSMakeSize(1400,950)]; [view loadHTMLString:fixtureHTML baseURL:url]; Until(^BOOL { return probe.loaded; });
        Check([Evaluate(view,@"document.querySelector('#weekResetNet').textContent==='未知' && document.querySelector('#monthResetNet').textContent==='已记录多用 65.71%' && document.querySelector('#weekResetNote').textContent.includes('1 次无法估算') && document.querySelector('#weekResetNote').textContent.includes('最后几分钟可能漏计') && document.querySelectorAll('#resetRows tr').length===3 && document.querySelector('#resetRows').textContent.includes('记录中断，未知')") boolValue],@"reset ledger rebuilds single-value weekly and monthly totals from positive, negative and unknown events");
        Check([Evaluate(view,@"document.querySelector('#weekExcess').textContent==='差额下限 −18.57%' && document.querySelector('#weekExcessNote').textContent.includes('2 天 × (100÷7)% = 28.57%') && document.querySelector('#weekExcessNote').textContent.includes('是否实际少用未知')") boolValue],@"partial negative cumulative difference is labeled as a lower bound rather than a confirmed loss");
        Check([Evaluate(view,@"(()=>{const rows=document.querySelectorAll('#resetRows tr');const last=rows[2].children,loss=rows[1].children,gap=rows[0].children;const first=JSON.parse(document.querySelector('#usage-data').textContent).hourlySamples.find(q=>q.used===2);return last[0].textContent!==last[1].textContent && last[1].textContent===new Date(first.at*1000).toLocaleString('zh-CN',{hour12:false}) && last[2].textContent==='98.00%' && last[3].textContent==='提前重置' && last[6].textContent==='已记录多用 75.71%' && loss[2].textContent==='100.00%' && loss[3].textContent==='到期重置' && loss[6].textContent==='已记录少用 10.00%' && gap[1].textContent!=='未记录' && gap[2].textContent==='90.00%' && gap[5].textContent==='记录中断，未知' && gap[6].textContent==='未知' && document.querySelector('#reset-ledger .game-notes').textContent.includes('不代表实际一定少用') && last[0].dataset.label==='推算重置时间' && last[1].dataset.label==='首次检测时间';})()") boolValue],@"reset ledger rows show signed recorded values without theoretical ranges and preserve unknown-gap status");
        Evaluate(view,@"document.querySelector('#reset-ledger').scrollIntoView({block:'start'})");
        Snapshot(view,[output stringByAppendingPathComponent:@"reset-ledger-desktop.png"]);
        [host setContentSize:NSMakeSize(390,900)];
        Evaluate(view,@"document.querySelector('#reset-ledger').scrollIntoView({block:'start'})");
        Check([Evaluate(view,@"document.documentElement.scrollWidth<=innerWidth+1 && [...document.querySelectorAll('#resetRows td:last-child')].every(e=>e.getBoundingClientRect().right<=innerWidth)") boolValue],@"reset ledger fits a narrow viewport without overflowing the page");
        Snapshot(view,[output stringByAppendingPathComponent:@"reset-ledger-mobile.png"]);
        [host setContentSize:NSMakeSize(1400,950)];
        Check([Evaluate(view,@"document.querySelector('#samplingStatus').textContent.includes('80') && document.querySelector('#tokenThrough').textContent !== '尚未返回' && document.querySelector('#insights').textContent.includes('不完整')") boolValue],@"save age, token-through date and incomplete comparisons render distinctly");
        Check([Evaluate(view,@"document.querySelector('#usedQuota').textContent==='31%' && document.querySelector('#remainingQuota').textContent==='69%' && document.querySelector('#remainingLabel').textContent.includes('当前剩余')") boolValue],@"fresh quota overrides older saved snapshots without changing sample totals");
        Check([Evaluate(view,@"document.querySelector('#dailyQuotaLabel').textContent.includes('部分记录') && document.querySelector('#dailyQuota').textContent.includes('无法计算')") boolValue],@"missing midnight baseline displays partial records rather than today usage");
        Check([Evaluate(view,@"document.querySelector('[data-mode=week]').click();document.querySelector('#periodRows tr button').textContent==='2026-10-12 至 2026-10-13' && !document.querySelector('#partialLegend').hidden && document.querySelector('#chart rect:last-of-type').classList.contains('partial')") boolValue],@"partial week shows the two actual days and distinguishes partial token coverage");
        Evaluate(view,@"document.querySelector('#chartTitle').scrollIntoView({block:'start'});true");
        Snapshot(view,[output stringByAppendingPathComponent:@"comparison.png"]);
        Evaluate(view,@"window.__csvURL=URL.createObjectURL;window.__csvClick=HTMLAnchorElement.prototype.click;URL.createObjectURL=b=>{b.text().then(s=>window.__csv=s);return 'blob:csv'};HTMLAnchorElement.prototype.click=function(){window.__csvName=this.download};document.querySelector('#export').click();true");
        Until(^BOOL { return [Evaluate(view,@"typeof window.__csv==='string'") boolValue]; });
        Check([Evaluate(view,@"(()=>{const lines=window.__csv.split('\\r\\n');return lines.at(-1)==='2026-10-12,2026-10-13,4000,1,2,10,' && window.__csvName.includes('week') && !window.__csv.includes('PRIVATE')})()") boolValue],@"CSV uses the visible partial period and keeps missing sample growth blank");
        Evaluate(view,@"URL.createObjectURL=window.__csvURL;HTMLAnchorElement.prototype.click=window.__csvClick;document.querySelector('#highDays button').click();true");
        Check([Evaluate(view,@"document.querySelector('#selectionText').textContent.includes('2026-10-12') && document.querySelectorAll('#tasks .task').length===1 && document.querySelector('#tasks').textContent.includes('PRIVATE_TITLE_earlier')") boolValue],@"a high-use date selects just that day even on a weekly chart");
        Evaluate(view,@"document.querySelector('#openReport').click();document.querySelector('#reportMode').value='range';document.querySelector('#reportMode').dispatchEvent(new Event('change'));true");
        Check([Evaluate(view,@"document.querySelector('#reportDate').disabled && document.querySelectorAll('#reportPreview tbody tr').length===1 && document.querySelectorAll('#reportPreview .task').length===1 && document.querySelector('#reportPreview').textContent.includes('没有可用的额度快照')") boolValue],@"range report follows drill-down without importing a later quota snapshot");
        Evaluate(view,@"document.querySelector('#closeReport').click();document.querySelector('#reportMode').value='week';document.querySelector('#clearSelection').click();document.querySelector('[data-mode=day]').click();true");
        Check([Evaluate(view,@"document.querySelector('#search').value='PRIVATE_TITLE_earlier'; document.querySelector('#search').dispatchEvent(new Event('input')); document.querySelectorAll('#tasks .task').length === 1") boolValue],@"an earlier daily observation remains searchable after later task updates");
        Check([Evaluate(view,@"document.querySelector('.task a').getAttribute('href') === 'codex://threads/THREAD_PRIVATE_unique'") boolValue],@"work details offer a local Codex link to the original task");
        Evaluate(view,@"document.querySelector('#search').value=''; document.querySelector('#search').dispatchEvent(new Event('input')); var memo=document.querySelector('.task textarea'); memo.value='PRIVATE_NOTE <script>alert(1)</script>'; memo.dispatchEvent(new Event('input')); document.querySelector('#openReport').click();");
        Check([Evaluate(view,@"document.querySelector('#reportDialog').open && document.querySelectorAll('#reportPreview .task').length === 14 && document.querySelectorAll('#tasks .task').length === 10") boolValue],@"weekly report includes all daily records beyond the current page");
        Evaluate(view,@"window.__cwReport=null; URL.createObjectURL=b=>{window.__cwBlob=b; return 'blob:fixture'}; HTMLAnchorElement.prototype.click=function(){window.__cwDownload=this.download}; document.querySelector('#downloadReport').click(); window.__cwBlob.text().then(t=>window.__cwReport=t); true");
        Until(^BOOL { return [Evaluate(view,@"typeof window.__cwReport === 'string'") boolValue]; });
        Check([Evaluate(view,@"!['PRIVATE_TITLE','PRIVATE_PATH','PRIVATE_PROJECT','PRIVATE_NOTE','THREAD_PRIVATE','9,182,345,678','usage-data','<script','data:image/'].some(s=>window.__cwReport.includes(s)) && window.__cwDownload.endsWith('.html')") boolValue],@"default HTML report contains no hidden raw payload, identifiers, private notes or unused cover");
        Snapshot(view,[output stringByAppendingPathComponent:@"report-preview.png"]);
        Evaluate(view,@"document.querySelector('#includeNotes').checked=true; document.querySelector('#includeNotes').dispatchEvent(new Event('change')); window.__cwReport=null; document.querySelector('#downloadReport').click(); window.__cwBlob.text().then(t=>window.__cwReport=t); true");
        Until(^BOOL { return [Evaluate(view,@"typeof window.__cwReport === 'string'") boolValue]; });
        Check([Evaluate(view,@"window.__cwReport.includes('PRIVATE_NOTE') && !window.__cwReport.includes('<script>alert') && !window.__cwReport.includes('PRIVATE_PATH')") boolValue],@"notes require an explicit choice and export as escaped text");
        Evaluate(view,@"document.querySelector('#reportDate').value=''; document.querySelector('#reportDate').dispatchEvent(new Event('change'))");
        if([Evaluate(view,@"window.__cwErrors.length") integerValue]) fprintf(stderr,"Browser errors: %s\n",[Evaluate(view,@"JSON.stringify(window.__cwErrors)") UTF8String]);
        Check([Evaluate(view,@"document.querySelector('#downloadReport').disabled && !document.querySelector('#reportError').hidden && window.__cwErrors.length === 0") boolValue],@"empty report date is rejected without a JavaScript exception");
        Evaluate(view,[NSString stringWithFormat:@"document.querySelector('#reportDate').value='%@'; document.querySelector('#reportMode').value='month'; document.querySelector('#reportMode').dispatchEvent(new Event('change')); window.print=()=>{window.__cwPrinted=true}; document.querySelector('#printReport').click()",today]);
        Check([Evaluate(view,@"window.__cwPrinted && document.body.classList.contains('printing') && document.querySelector('#reportPreview h1').textContent.includes('月报')") boolValue],@"month report print action selects the full report layout");
        // Apply the actual print stylesheet without relying on offscreen Cocoa print page counts.
        Evaluate(view,@"var printStyle=document.createElement('style'); printStyle.id='print-review'; printStyle.textContent=[...document.styleSheets[0].cssRules].filter(r=>r.type===CSSRule.MEDIA_RULE && r.conditionText==='print').flatMap(r=>[...r.cssRules].map(x=>x.cssText)).join('\\n'); document.head.append(printStyle); true");
        Check([Evaluate(view,@"!document.querySelector('#reportDialog').open && getComputedStyle(document.querySelector('main')).display === 'none' && getComputedStyle(document.querySelector('#printCopy')).display === 'block' && document.querySelectorAll('#printCopy .task').length === 14 && document.querySelector('#printCopy').scrollHeight < 10000") boolValue],@"print stylesheet uses bounded report content outside the modal with all work rows");
        Snapshot(view,[output stringByAppendingPathComponent:@"print-layout.png"]);
        Evaluate(view,@"document.querySelector('#print-review').remove()");
        Evaluate(view,@"window.dispatchEvent(new Event('afterprint')); document.querySelector('#includeNotes').checked=false; document.querySelector('#includeNotes').dispatchEvent(new Event('change')); window.__cwReport=null; document.querySelector('#downloadReport').click(); window.__cwBlob.text().then(t=>window.__cwReport=t); true");
        Until(^BOOL { return [Evaluate(view,@"typeof window.__cwReport === 'string'") boolValue]; });
        NSString *exported = Evaluate(view,@"window.__cwReport"); [exported writeToFile:[output stringByAppendingPathComponent:@"shared-report.html"] atomically:YES encoding:NSUTF8StringEncoding error:nil];
        [host setContentSize:NSMakeSize(390,900)];
        Until(^BOOL { return [Evaluate(view,@"innerWidth === 390") boolValue]; });
        Check([Evaluate(view,@"document.documentElement.scrollWidth <= innerWidth+1 && document.querySelector('#reportDialog').scrollWidth <= document.querySelector('#reportDialog').clientWidth+1") boolValue],@"report options and preview fit a narrow screen");
        Snapshot(view,[output stringByAppendingPathComponent:@"report-mobile.png"]);
        probe.loaded=NO; [host setContentSize:NSMakeSize(900,1100)]; [view loadHTMLString:exported baseURL:nil]; Until(^BOOL { return probe.loaded; });
        Check([Evaluate(view,@"document.querySelectorAll('script').length === 0 && document.querySelectorAll('.task').length === 14 && document.querySelectorAll('tbody tr').length === 13 && document.documentElement.scrollWidth <= innerWidth+1") boolValue],@"exported month report renders independently with every daily row and no script data");
        Snapshot(view,[output stringByAppendingPathComponent:@"shared-report.png"]);
        // Reload the same shared UI with a reset-day snapshot, including pre-start usage.
        NSDateFormatter *local = [NSDateFormatter new]; local.dateFormat=@"yyyy-MM-dd HH:mm:ss"; local.locale=[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
        NSTimeInterval resetRead = [local dateFromString:@"2026-10-13 16:00:00"].timeIntervalSince1970;
        fixture[@"hourlySamples"] = @[];
        fixture[@"currentQuota"] = @{@"at":@(resetRead),@"date":today,@"used":@32,@"duration":@10080,@"reset":@([local dateFromString:@"2026-10-20 13:33:25"].timeIntervalSince1970),@"source":@"refresh",@"limitId":@"codex"};
        json = [[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:fixture options:0 error:nil] encoding:NSUTF8StringEncoding] stringByReplacingOccurrencesOfString:@"<" withString:@"\\u003c"];
        fixtureHTML = [source stringByReplacingCharactersInRange:NSMakeRange(NSMaxRange(jsonStart),jsonEnd.location-NSMaxRange(jsonStart)) withString:json];
        probe.loaded=NO; [host setContentSize:NSMakeSize(390,900)]; [view loadHTMLString:fixtureHTML baseURL:url]; Until(^BOOL { return probe.loaded; });
        Check([Evaluate(view,@"document.querySelector('#usedQuotaLabel').textContent==='今日重置后已用' && document.querySelector('#dailyQuota').textContent==='32%' && document.querySelector('#dailyQuotaNote').textContent.includes('推算') && document.querySelector('#dailyQuotaNote').textContent.includes('不含今日重置前') && document.documentElement.scrollWidth<=innerWidth+1 && window.__cwErrors.length===0") boolValue],@"reset-day UI shows service total with scope and fits a narrow screen");
        Snapshot(view,[output stringByAppendingPathComponent:@"daily-quota-reset.png"]);
        NSTimeInterval dayStart = [local dateFromString:@"2026-10-13 00:00:00"].timeIntervalSince1970;
        NSTimeInterval priorCycleReset = [local dateFromString:@"2026-10-19 13:33:25"].timeIntervalSince1970;
        [daily addObject:@{@"date":today,@"firstAt":@(dayStart),@"firstUsedPercent":@20,@"firstReset":@(priorCycleReset),@"lastAt":@(dayStart+3600),@"lastUsedPercent":@26,@"longDurationMins":@10080,@"limitId":@"codex"}];
        fixture[@"currentQuota"] = @{@"at":@(dayStart+3900),@"date":today,@"used":@32,@"duration":@10080,@"reset":@(priorCycleReset),@"source":@"refresh",@"limitId":@"codex"};
        json = [[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:fixture options:0 error:nil] encoding:NSUTF8StringEncoding] stringByReplacingOccurrencesOfString:@"<" withString:@"\\u003c"];
        fixtureHTML = [source stringByReplacingCharactersInRange:NSMakeRange(NSMaxRange(jsonStart),jsonEnd.location-NSMaxRange(jsonStart)) withString:json];
        probe.loaded=NO; [view loadHTMLString:fixtureHTML baseURL:url]; Until(^BOOL { return probe.loaded; });
        Check([Evaluate(view,@"document.querySelector('#usedQuota').textContent==='32%' && document.querySelector('#dailyQuotaLabel').textContent==='今日已用' && document.querySelector('#dailyQuota').textContent==='12.00 百分点' && document.querySelector('#dailyQuotaNote').textContent.includes('零点') && window.__cwErrors.length===0") boolValue],@"complete daily UI subtracts midnight baseline and keeps cycle total separate");

        fixture[@"generatedAt"] = @(dayStart+3900);
        fixture[@"days"] = @[@{@"date":today,@"firstAt":@(dayStart),@"firstUsedPercent":@0,@"firstReset":@(dayStart+3900+2*86400),@"lastAt":@(dayStart+3600),@"lastUsedPercent":@18,@"longDurationMins":@10080,@"limitId":@"codex"}];
        fixture[@"currentQuota"] = @{@"at":@(dayStart+3900),@"date":today,@"used":@18,@"duration":@10080,@"reset":@(dayStart+3900+2*86400),@"source":@"refresh",@"limitId":@"codex"};
        json = [[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:fixture options:0 error:nil] encoding:NSUTF8StringEncoding] stringByReplacingOccurrencesOfString:@"<" withString:@"\\u003c"];
        fixtureHTML = [source stringByReplacingCharactersInRange:NSMakeRange(NSMaxRange(jsonStart),jsonEnd.location-NSMaxRange(jsonStart)) withString:json];
        fixtureHTML=[fixtureHTML stringByReplacingOccurrencesOfString:@"Date.now()/1000" withString:[NSString stringWithFormat:@"(window.__cwClock ?? %@)",fixture[@"generatedAt"]]]; probe.loaded=NO; [host setContentSize:NSMakeSize(900,950)]; [view loadHTMLString:fixtureHTML baseURL:url]; Until(^BOOL { return probe.loaded; });
        Check([Evaluate(view,@"document.querySelector('#gameDaily').textContent.includes('超过每日参照') && document.querySelector('#gameSvgHeadline').textContent.includes('少用') && document.querySelector('#gameSvgNet').textContent==='53.43%' && window.__cwErrors.length===0") boolValue],@"daily surplus can coexist with a negative cycle estimate in the real SVG UI");
        Evaluate(view,@"document.querySelector('#quota-game').scrollIntoView({block:'start'})"); Snapshot(view,[output stringByAppendingPathComponent:@"quota-game-negative.png"]);
        Evaluate(view,@"window.__cwClock=JSON.parse(document.querySelector('#usage-data').textContent).generatedAt+3901; URL.createObjectURL=b=>{b.text().then(t=>window.__expiredSVG=t);return 'blob:expired'};HTMLAnchorElement.prototype.click=function(){};document.querySelector('#downloadGame').click();true");
        Until(^BOOL { return [Evaluate(view,@"typeof window.__expiredSVG==='string'") boolValue]; });
        Check([Evaluate(view,@"document.querySelector('#remainingLabel').textContent.includes('已过期') && document.querySelector('#gameDaily').textContent.includes('已过期') && window.__expiredSVG.includes('已过期') && !window.__expiredSVG.includes('53.43%')") boolValue],@"exporting after expiry clears the obsolete estimate from both the page and the SVG");
        fixture[@"currentQuota"] = @{@"at":@(dayStart+3900),@"date":today,@"used":@18,@"duration":@10080,@"reset":@(dayStart+3900+2*86400),@"source":@"cached",@"limitId":@"codex"};
        json = [[[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:fixture options:0 error:nil] encoding:NSUTF8StringEncoding] stringByReplacingOccurrencesOfString:@"<" withString:@"\\u003c"];
        fixtureHTML = [source stringByReplacingCharactersInRange:NSMakeRange(NSMaxRange(jsonStart),jsonEnd.location-NSMaxRange(jsonStart)) withString:json];
        probe.loaded=NO; [view loadHTMLString:fixtureHTML baseURL:url]; Until(^BOOL { return probe.loaded; });
        Check([Evaluate(view,@"document.querySelector('#gameSvgNet').textContent==='未知' && document.querySelector('#gameFormula').textContent.includes('数据不足')") boolValue],@"cached quota becomes unknown in the game instead of a zero gain");
        probe.loaded=NO; [host setContentSize:NSMakeSize(760,300)]; NSURL *gameURL=[NSURL fileURLWithPath:gamePath]; [view loadFileURL:gameURL allowingReadAccessToURL:gameURL.URLByDeletingLastPathComponent]; Until(^BOOL { return probe.loaded; });
        Check([Evaluate(view,@"document.querySelector('svg').getAttribute('viewBox')==='0 0 760 300' && document.querySelector('#gameSvgNet').textContent.length>0 && document.querySelectorAll('script').length===0") boolValue],@"exported SVG opens independently as a vector image");
        Snapshot(view,[output stringByAppendingPathComponent:@"quota-supply-preview.png"]);
        printf("HTML interaction checks passed\n");
    } return 0;
}
