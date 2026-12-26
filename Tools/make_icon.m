#import <Cocoa/Cocoa.h>
int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3) return 2;
        NSString *folder = [NSString stringWithUTF8String:argv[1]];
        NSImage *icon = [[NSImage alloc] initWithContentsOfFile:[NSString stringWithUTF8String:argv[2]]];
        if (!icon) { fprintf(stderr, "Unable to read the shared AppIcon.png\n"); return 1; }
        for (NSNumber *size in @[@16,@32,@128,@256,@512]) for (NSNumber *scale in @[@1,@2]) {
            NSInteger side = size.integerValue*scale.integerValue;
            NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL pixelsWide:side pixelsHigh:side bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
            [NSGraphicsContext saveGraphicsState]; [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap]];
            NSGraphicsContext.currentContext.imageInterpolation = NSImageInterpolationHigh;
            [icon drawInRect:NSMakeRect(0,0,side,side) fromRect:NSZeroRect operation:NSCompositingOperationCopy fraction:1];
            [NSGraphicsContext restoreGraphicsState];
            NSString *name = [NSString stringWithFormat:@"icon_%@x%@%@.png",size,size,scale.integerValue==2 ? @"@2x" : @""];
            [[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:[folder stringByAppendingPathComponent:name] atomically:YES];
        }
    } return 0;
}
