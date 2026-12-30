// Adds a virtual 2x display for as long as it runs, so a build machine's pictures come out at Retina size. For the teaser branch only.
#import <AppKit/AppKit.h>
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)w height:(unsigned int)h refreshRate:(double)r;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(nonatomic) unsigned int hiDPI;
@property(retain, nonatomic) NSArray *modes;
@end
@interface CGVirtualDisplayDescriptor : NSObject
@property(retain, nonatomic) dispatch_queue_t queue;
@property(retain, nonatomic) NSString *name;
@property(nonatomic) unsigned int maxPixelsWide, maxPixelsHigh, productID, vendorID, serialNum;
@property(nonatomic) CGSize sizeInMillimeters;
@end
@interface CGVirtualDisplay : NSObject
@property(readonly, nonatomic) unsigned int displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)d;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)s;
@end
int main(void) { @autoreleasepool {
  [NSApplication sharedApplication];
  Class D = NSClassFromString(@"CGVirtualDisplayDescriptor"), S = NSClassFromString(@"CGVirtualDisplaySettings"),
        M = NSClassFromString(@"CGVirtualDisplayMode"), V = NSClassFromString(@"CGVirtualDisplay");
  CGVirtualDisplayDescriptor *d = [D new];
  d.queue = dispatch_get_main_queue(); d.name = @"Retina"; d.maxPixelsWide = 3840; d.maxPixelsHigh = 2400;
  d.sizeInMillimeters = CGSizeMake(600, 375); d.productID = 0x1234; d.vendorID = 0x3456; d.serialNum = 1;
  CGVirtualDisplay *v = [[V alloc] initWithDescriptor:d];
  CGVirtualDisplaySettings *s = [S new]; s.hiDPI = 1;
  s.modes = @[[[M alloc] initWithWidth:1920 height:1200 refreshRate:60]];
  printf("RETINA: display %u applied %d\n", v.displayID, [v applySettings:s]);
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:3]];
  for (NSScreen *n in NSScreen.screens) printf("RETINA: screen %s scale %.0f\n", NSStringFromRect(n.frame).UTF8String, n.backingScaleFactor);
  fflush(stdout);
  [[NSRunLoop currentRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:600]];
} return 0; }
