#import <Cocoa/Cocoa.h>

BOOL CWNumber(id value);
NSDictionary *CWParseLimits(NSDictionary *result, NSError **error);
NSString *CWResetText(id timestamp, NSDate *now);
NSString *CWDateKey(NSDate *date);
NSString *CWAccountKey(NSDictionary *account);
NSString *CWCollectionStatus(NSDictionary *profile, NSDate *now);
NSDictionary *CWDailyQuotaStatus(NSDictionary *profile, NSDictionary *quota, NSDate *now);
NSDictionary *CWQuotaGameStatus(NSDictionary *profile, NSDictionary *quota, NSDate *now);

@interface CodexUsageReader : NSObject
@property(nonatomic, copy) NSString *cliPath;
@property(nonatomic) BOOL includeActivity;
+ (NSString *)discoverCLI;
- (NSDictionary *)readUsage:(NSError **)error;
- (void)cancel;
@end

@interface UsageHistory : NSObject
@property(nonatomic, readonly) NSString *path;
@property(nonatomic, readonly) NSDictionary *data;
- (instancetype)initWithPath:(NSString *)path;
- (BOOL)recordUsage:(NSDictionary *)usage at:(NSDate *)date error:(NSError **)error;
- (BOOL)observeUsage:(NSDictionary *)usage at:(NSDate *)date error:(NSError **)error;
- (BOOL)isRecordDueAt:(NSDate *)date account:(NSString *)key;
- (NSArray<NSDictionary *> *)rowsForAccount:(NSString *)key;
- (NSString *)CSVForAccount:(NSString *)key;
@end
