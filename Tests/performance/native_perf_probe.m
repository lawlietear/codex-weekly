#import <Foundation/Foundation.h>
#import <sys/resource.h>
#import <time.h>
#import "Usage.h"

static double Stamp(NSString *value) {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.timeZone = [NSTimeZone timeZoneWithName:@"Asia/Shanghai"];
    formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    return [formatter dateFromString:value].timeIntervalSince1970;
}

static double MonotonicSeconds(void) {
    struct timespec value;
    clock_gettime(CLOCK_MONOTONIC, &value);
    return value.tv_sec + value.tv_nsec / 1000000000.0;
}

static id NetPoints(NSDictionary *result) {
    return result[@"netPoints"] ?: NSNull.null;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3) return 2;
        setenv("TZ","Asia/Shanghai",1); tzset();
        NSString *seed = [NSString stringWithUTF8String:argv[1]];
        NSString *path = [NSString stringWithUTF8String:argv[2]];
        NSData *seedBytes = [NSData dataWithContentsOfFile:seed];
        if (!seedBytes || ![seedBytes writeToFile:path atomically:YES]) return 3;
        UsageHistory *history = [[UsageHistory alloc] initWithPath:path];
        double startAt = Stamp(@"2026-10-31 00:00:00");
        double reset = Stamp(@"2026-11-02 13:33:25");
        unsigned long long bytesWritten = 0;
        double begin = MonotonicSeconds();
        for (int index = 0; index < 13; index++) {
          @autoreleasepool {
            double at = startAt + index * 300;
            double used = 35.0 + (index % 7) * 0.13;
            NSDictionary *window = @{@"usedPercent":@(used),@"resetsAt":@(reset),@"windowDurationMins":@10080};
            NSDictionary *usage = @{@"accountKey":@"synthetic-account",@"limitId":@"codex",@"long":window};
            NSDate *date = [NSDate dateWithTimeIntervalSince1970:at];
            NSError *error = nil;
            BOOL saved = [history isRecordDueAt:date account:@"synthetic-account"]
                ? [history recordUsage:usage at:date error:&error]
                : [history observeUsage:usage at:date error:&error];
            if (!saved) {
                fprintf(stderr,"refresh %d failed: %s\n",index,error.localizedDescription.UTF8String ?: "unknown");
                return 4;
            }
            NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:&error];
            bytesWritten += [attributes[NSFileSize] unsignedLongLongValue];
          }
        }
        double elapsed = MonotonicSeconds() - begin;
        struct rusage usage;
        getrusage(RUSAGE_SELF,&usage);
        unsigned long long peakRSS = (unsigned long long)usage.ru_maxrss;
        NSDictionary *profile = history.data[@"accounts"][@"synthetic-account"];
        NSDictionary *quota = profile[@"quotaObservation"];
        NSDate *now = [NSDate dateWithTimeIntervalSince1970:[quota[@"at"] doubleValue]];
        id fullNet = NetPoints(CWQuotaGameStatus(profile,quota,now));
        id slimNet = NetPoints(CWQuotaGameStatus(nil,quota,now));
        if (![fullNet isEqual:slimNet]) return 5;
        double fullTimes[3], slimTimes[3];
        for (int index = 0; index < 3; index++) {
            double cardBegin = MonotonicSeconds();
            (void)CWQuotaGameStatus(profile,quota,now);
            fullTimes[index] = MonotonicSeconds() - cardBegin;
            cardBegin = MonotonicSeconds();
            (void)CWQuotaGameStatus(nil,quota,now);
            slimTimes[index] = MonotonicSeconds() - cardBegin;
        }
        double sortedFull[3] = {fullTimes[0],fullTimes[1],fullTimes[2]};
        double sortedSlim[3] = {slimTimes[0],slimTimes[1],slimTimes[2]};
        for (int a=0;a<3;a++) for (int b=a+1;b<3;b++) {
            if (sortedFull[a]>sortedFull[b]) {double x=sortedFull[a];sortedFull[a]=sortedFull[b];sortedFull[b]=x;}
            if (sortedSlim[a]>sortedSlim[b]) {double x=sortedSlim[a];sortedSlim[a]=sortedSlim[b];sortedSlim[b]=x;}
        }
        double fullCard = sortedFull[1], slimCard = sortedSlim[1];
        printf("{\"seconds\":%.9f,\"refreshes\":13,\"writeBytes\":%llu,\"finalBytes\":%llu,\"peakRSSBytes\":%llu,\"cardFullSeconds\":%.9f,\"cardSlimSeconds\":%.9f,\"cardNetPoints\":%.12g}\n",
            elapsed,bytesWritten,[[[NSFileManager.defaultManager attributesOfItemAtPath:path error:nil] objectForKey:NSFileSize] unsignedLongLongValue],peakRSS,fullCard,slimCard,[fullNet doubleValue]);
        return 0;
    }
}
