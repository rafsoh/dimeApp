// A Retina display that exists only while this runs, for Macs without one, such as GitHub's. Made the main display, so
// Dime opens on it and its menu bar item is there too. It uses a private part of CoreGraphics, so it's for capturing
// the store's pictures only, and never part of the app. Build: clang -fobjc-arc -framework AppKit -o retina retina.m
#import <AppKit/AppKit.h>

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(NSUInteger)width height:(NSUInteger)height refreshRate:(double)rate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic) unsigned int hiDPI;
@property(nonatomic, strong) NSArray<CGVirtualDisplayMode *> *modes;
@end

@interface CGVirtualDisplayDescriptor : NSObject
@property(nonatomic, strong) dispatch_queue_t queue;
@property(nonatomic, strong) NSString *name;
@property(nonatomic) unsigned int maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum;
@property(nonatomic) CGSize sizeInMillimeters;
@end

@interface CGVirtualDisplay : NSObject
@property(nonatomic, readonly) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

int main(void) {
    @autoreleasepool {
        CGVirtualDisplayDescriptor *descriptor = [NSClassFromString(@"CGVirtualDisplayDescriptor") new];
        descriptor.queue = dispatch_get_main_queue();
        descriptor.name = @"Dime store pictures";
        descriptor.maxPixelsWide = 2880;
        descriptor.maxPixelsHigh = 1800;
        descriptor.sizeInMillimeters = CGSizeMake(330, 206);
        descriptor.productID = 0x1234;
        descriptor.vendorID = 0x3456;
        descriptor.serialNum = 1;
        CGVirtualDisplay *display = [[NSClassFromString(@"CGVirtualDisplay") alloc] initWithDescriptor:descriptor];
        CGVirtualDisplaySettings *settings = [NSClassFromString(@"CGVirtualDisplaySettings") new];
        settings.hiDPI = 1;
        settings.modes = @[[[NSClassFromString(@"CGVirtualDisplayMode") alloc] initWithWidth:1440 height:900 refreshRate:60]];
        if (!display || ![display applySettings:settings]) { printf("RETINA failed\n"); return 1; }
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:3]];

        // The display at the origin is the main one.
        CGDirectDisplayID others[8];
        uint32_t count = 0;
        CGGetActiveDisplayList(8, others, &count);
        CGDisplayConfigRef config;
        CGBeginDisplayConfiguration(&config);
        CGConfigureDisplayOrigin(config, display.displayID, 0, 0);
        for (uint32_t i = 0; i < count; i++) {
            if (others[i] != display.displayID) CGConfigureDisplayOrigin(config, others[i], 1440, 0);
        }
        CGError error = CGCompleteDisplayConfiguration(config, kCGConfigureForAppOnly);
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:2]];

        CGDisplayModeRef mode = CGDisplayCopyDisplayMode(display.displayID);
        printf("RETINA %zux%zu pt, %zux%zu px, main %d, error %d\n", CGDisplayModeGetWidth(mode), CGDisplayModeGetHeight(mode),
               CGDisplayModeGetPixelWidth(mode), CGDisplayModeGetPixelHeight(mode), CGMainDisplayID() == display.displayID, error);
        fflush(stdout);
        [NSRunLoop.mainRunLoop run];
    }
}
