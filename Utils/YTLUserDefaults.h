#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

NSDictionary<NSString *, NSString *> *YTLTabTitleKeys(void);
NSArray<NSString *> *YTLDefaultTabOrder(void);
NSArray<NSString *> *YTLConfiguredTabOrder(void);
NSNumber * _Nullable YTLTabVisibility(NSString *identifier);
void YTLSetTabVisibility(NSString *identifier, BOOL visible);
NSString *YTLStartupTab(void);

@interface YTLUserDefaults : NSUserDefaults

@property (class, readonly, strong) YTLUserDefaults *standardUserDefaults;

- (void)reset;

+ (void)resetUserDefaults;

@end

NS_ASSUME_NONNULL_END
