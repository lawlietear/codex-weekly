#import <Foundation/Foundation.h>
#import "../Sources/Analysis.h"
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 4) return 2;
        NSError *error = nil;
        NSData *data = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:argv[1]]];
        NSDictionary *history = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
        NSDictionary *profiles = history[@"accounts"];
        if (profiles.count != 1) { fprintf(stderr,"Export requires an explicitly selected single-account history.\n"); return 1; }
        BOOL ok = CWWriteAnalysis(profiles.allValues.firstObject,[NSString stringWithUTF8String:argv[2]],[NSString stringWithUTF8String:argv[3]],&error);
        if (!ok) fprintf(stderr,"%s\n",error.localizedDescription.UTF8String);
        return ok ? 0 : 1;
    }
}
