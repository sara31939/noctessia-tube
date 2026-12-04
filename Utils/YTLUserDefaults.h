#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

NSDictionary<NSString *, NSString *> *YTLTabTitleKeys(void);
NSArray<NSString *> *YTLConfiguredTabOrder(void);
NSString *YTLStartupTab(void);

@interface YTLUserDefaults : NSUserDefaults

@property (class, readonly, strong) YTLUserDefaults *standardUserDefaults;

- (void)reset;

+ (void)resetUserDefaults;

@end

NS_ASSUME_NONNULL_END
