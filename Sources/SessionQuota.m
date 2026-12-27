#import "SessionQuota.h"
#import "Usage.h"
#include <stdio.h>
#include <string.h>
#include <time.h>

// Most session events use UTC with exactly three fractional digits. Keep the
// ISO formatter for other precision, offsets and noncanonical dates.
static NSDate *CWUTCDate(NSString *timestamp) {
    const char *s = timestamp.UTF8String;
    if (!s || strlen(s)!=24 || s[19]!='.' || s[23]!='Z' || strspn(s+20,"0123456789")!=3) return nil;
    struct tm parts = {0};
    if (strptime(s,"%Y-%m-%dT%H:%M:%S",&parts)!=s+19) return nil;
    int day=parts.tm_mday, second=parts.tm_sec;
    time_t whole=timegm(&parts);
    if (parts.tm_mday!=day || parts.tm_sec!=second) return nil;
    int millis=(s[20]-'0')*100+(s[21]-'0')*10+(s[22]-'0');
    return [NSDate dateWithTimeIntervalSince1970:whole+millis/1000.0];
}

NSArray<NSDictionary *> *CWReadSessionQuota(NSString *accountKey) {
    if (!accountKey.length) return @[];
    static NSMutableDictionary *cache;
    static dispatch_once_t once; dispatch_once(&once, ^{ cache=[NSMutableDictionary dictionary]; });
    NSString *home=NSProcessInfo.processInfo.environment[@"CODEX_HOME"];
    if (!home.length) home=[NSHomeDirectory() stringByAppendingPathComponent:@".codex"];
    NSMutableArray *all=[NSMutableArray array];
    NSISO8601DateFormatter *fractional=[NSISO8601DateFormatter new];
    fractional.formatOptions=NSISO8601DateFormatWithInternetDateTime|NSISO8601DateFormatWithFractionalSeconds;
    NSISO8601DateFormatter *seconds=[NSISO8601DateFormatter new];
    for (NSString *folder in @[@"sessions",@"archived_sessions"]) {
        NSURL *root=[NSURL fileURLWithPath:[home stringByAppendingPathComponent:folder]];
        NSDirectoryEnumerator *files=[NSFileManager.defaultManager enumeratorAtURL:root includingPropertiesForKeys:@[NSURLIsRegularFileKey,NSURLFileSizeKey,NSURLContentModificationDateKey] options:NSDirectoryEnumerationSkipsHiddenFiles errorHandler:nil];
        for (NSURL *url in files) {
            if (![url.pathExtension isEqual:@"jsonl"]) continue;
            NSDictionary *attrs=[url resourceValuesForKeys:@[NSURLIsRegularFileKey,NSURLFileSizeKey,NSURLContentModificationDateKey] error:nil];
            if (![attrs[NSURLIsRegularFileKey] boolValue]) continue;
            NSString *key=[accountKey stringByAppendingFormat:@":%@",url.path];
            NSDictionary *old=cache[key];
            if ([old[@"size"] isEqual:attrs[NSURLFileSizeKey]] && [old[@"modified"] isEqual:attrs[NSURLContentModificationDateKey]]) { [all addObjectsFromArray:old[@"rows"]]; continue; }
            FILE *file=fopen(url.fileSystemRepresentation,"r"); if (!file) continue;
            char *line=NULL; size_t capacity=0; ssize_t length=getline(&line,&capacity,file);
            NSDictionary *meta=length>0 ? [NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:line length:length] options:0 error:nil] : nil;
            if (![meta isKindOfClass:NSDictionary.class]) meta=nil;
            NSDictionary *header=[meta[@"payload"] isKindOfClass:NSDictionary.class] ? meta[@"payload"] : nil;
            id creator=header[@"creator_account_id"];
            BOOL matched=[meta[@"type"] isEqual:@"session_meta"] && [creator isKindOfClass:NSString.class] &&
                [CWAccountKey(@{@"type":@"chatgpt",@"id":creator}) isEqual:accountKey];
            NSMutableArray *rows=[NSMutableArray array];
            if (matched) while ((length=getline(&line,&capacity,file))>0) {
                if (!strstr(line,"\"rate_limits\"")) continue;
                @autoreleasepool {
                    id event=[NSJSONSerialization JSONObjectWithData:[NSData dataWithBytes:line length:length] options:0 error:nil];
                    if (![event isKindOfClass:NSDictionary.class] || ![event[@"type"] isEqual:@"event_msg"]) continue;
                    NSDictionary *payload=event[@"payload"];
                    if (![payload isKindOfClass:NSDictionary.class] || ![payload[@"type"] isEqual:@"token_count"]) continue;
                    NSDictionary *limits=payload[@"rate_limits"];
                    if (![limits isKindOfClass:NSDictionary.class] || ![limits[@"limit_id"] isKindOfClass:NSString.class] || ![event[@"timestamp"] isKindOfClass:NSString.class]) continue;
                    NSDate *at=nil;
                    for (NSString *name in @[@"primary",@"secondary"]) {
                        NSDictionary *w=limits[name];
                        if (![w isKindOfClass:NSDictionary.class] || ![w[@"window_minutes"] isEqual:@10080] ||
                            !CWNumber(w[@"used_percent"]) || !CWNumber(w[@"resets_at"])) continue;
                        double used=[w[@"used_percent"] doubleValue],reset=[w[@"resets_at"] doubleValue];
                        if (used<0 || used>100) continue;
                        if (!at) {
                            NSString *stamp=event[@"timestamp"];
                            at=CWUTCDate(stamp) ?: [fractional dateFromString:stamp] ?: [seconds dateFromString:stamp];
                            if (!at) break;
                        }
                        [rows addObject:@{@"at":@(at.timeIntervalSince1970),@"date":CWDateKey(at),@"used":@(used),@"reset":@(reset),@"duration":@10080,@"limitId":limits[@"limit_id"],@"source":@"session"}];
                    }
                }
            }
            free(line); fclose(file);
            if (attrs[NSURLFileSizeKey] && attrs[NSURLContentModificationDateKey]) cache[key]=@{@"size":attrs[NSURLFileSizeKey],@"modified":attrs[NSURLContentModificationDateKey],@"rows":rows};
            [all addObjectsFromArray:rows];
        }
    }
    return all;
}
