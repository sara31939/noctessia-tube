#import "NSBundle+YTLite.h"

#if __has_include(<roothide.h>)
#import <roothide.h>
#endif

#ifndef THEOS_PACKAGE_INSTALL_PREFIX
#define THEOS_PACKAGE_INSTALL_PREFIX ""
#endif

@implementation NSBundle (YTLite)

+ (NSBundle *)ytl_defaultBundle {
    static NSBundle *bundle = nil;
    static dispatch_once_t onceToken;

    dispatch_once(&onceToken, ^{
        NSString *tweakBundlePath = [[NSBundle mainBundle] pathForResource:@"YTLite" ofType:@"bundle"];
        NSString *bundlePath = @"/Library/Application Support/YTLite.bundle";
#if __has_include(<roothide.h>)
        bundlePath = jbroot(bundlePath);
#else
        bundlePath = [@THEOS_PACKAGE_INSTALL_PREFIX stringByAppendingString:bundlePath];
#endif

        bundle = [NSBundle bundleWithPath:tweakBundlePath ?: bundlePath];
    });

    return bundle;
}

@end
