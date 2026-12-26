// From the project root: clang -fobjc-arc -framework Cocoa Tools/export_mini_type.m -o temp/export-type
// Run temp/export-type Resources/Mini, then use the project's Pillow runtime:
// temp/mac-validation-venv/bin/python Tools/pack_mini_type.py Resources/Mini
#import "../Sources/StormDial.m"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return 1;
        [NSApplication sharedApplication];
        NSString *dest = [NSString stringWithUTF8String:argv[1]];
        const int scale = 3, cols = 8, cellWidth = 164, cellHeight = 52;
        NSFont *caption = [NSFont fontWithName:@"STSongti-SC-Regular" size:9.5];
        if (!caption) return 1;
        NSMutableArray *keys = [NSMutableArray arrayWithObject:@"title"];
        for (int i=0;i<=100;i++) [keys addObject:[NSString stringWithFormat:@"%d%%",i]];
        [keys addObjectsFromArray:@[@"—",@"本周余量",@"上次余量",@"正在读取…",@"等待读取周额度",
                                    @"重置时间未知",@"重置待确认",@"距重置  ",@" 天 ",@" 小时 ",@" 小时",@" 分钟",@" 分"]];
        for (int i=0;i<=99;i++) [keys addObject:@(i).stringValue];
        int rows = ((int)keys.count+cols-1)/cols;
        NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:cols*cellWidth*scale pixelsHigh:rows*cellHeight*scale bitsPerSample:8 samplesPerPixel:4
            hasAlpha:YES isPlanar:NO colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
        rep.size = NSMakeSize(cols*cellWidth,rows*cellHeight);
        [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:rep]];
        NSMutableDictionary *slices = [NSMutableDictionary dictionary];
        for (NSUInteger i=0;i<keys.count;i++) {
            NSString *key=keys[i];
            NSInteger x=(i%cols)*cellWidth, top=(i/cols)*cellHeight;
            [NSGraphicsContext saveGraphicsState];
            NSAffineTransform *tr=[NSAffineTransform transform];
            [tr translateXBy:x yBy:rows*cellHeight-top-cellHeight]; [tr concat];
            NSInteger w=cellWidth;
            BOOL full=[key isEqual:@"title"] || [key hasSuffix:@"%"] || [key isEqual:@"—"];
            if (i==0) {
                // Mac draws the title at y=142. This tile covers y=112..164.
                NSAffineTransform *offset=[NSAffineTransform transform];
                [offset translateXBy:0 yBy:-112]; [offset concat]; DrawMasthead();
            } else if ([key hasSuffix:@"%"] || [key isEqual:@"—"]) {
                DrawReading(key,19); // tile covers y=60..112, baseline 79
            } else {
                BOOL label=[key isEqual:@"本周余量"] || [key isEqual:@"上次余量"];
                NSDictionary *style=@{NSFontAttributeName:caption, NSForegroundColorAttributeName:label ? [Paper() colorWithAlphaComponent:.92] : Copper()};
                w=ceil([key sizeWithAttributes:style].width*scale);
                [key drawAtPoint:NSMakePoint(0,0) withAttributes:style];
            }
            [NSGraphicsContext restoreGraphicsState];
            slices[key]=full ? @[@(x*scale),@(top*scale),@(cellWidth*scale),@(cellHeight*scale)] :
                @[@(x*scale),@((top+cellHeight-18)*scale),@(w),@(18*scale)];
        }
        NSData *png=[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        NSData *json=[NSJSONSerialization dataWithJSONObject:slices options:NSJSONWritingSortedKeys error:nil];
        return !([png writeToFile:[dest stringByAppendingPathComponent:@"type.png"] atomically:YES] &&
                 [json writeToFile:[dest stringByAppendingPathComponent:@"type.json"] atomically:YES]);
    }
}
