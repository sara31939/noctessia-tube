#import "../YouTubeHeader/YTAlertView.h"
#import "../YouTubeHeader/YTIGuideResponse.h"
#import "../YouTubeHeader/YTIGuideResponseSupportedRenderers.h"
#import "../YouTubeHeader/YTIPivotBarSupportedRenderers.h"
#import "../YouTubeHeader/YTIPivotBarRenderer.h"
#import "../YouTubeHeader/YTIBrowseRequest.h"
#import "../YouTubeHeader/YTISectionListRenderer.h"
#import "../YouTubeHeader/YTQTMButton.h"
#import "../YouTubeHeader/YTIButtonRenderer.h"
#import "../YouTubeHeader/YTVideoQualitySwitchOriginalController.h"
#import "../YouTubeHeader/YTWatchController.h"
#import "../YouTubeHeader/YTPlayerOverlay.h"
#import "../YouTubeHeader/YTPlayerOverlayProvider.h"
#import "../YouTubeHeader/YTSettingsViewController.h"
#import "../YouTubeHeader/YTSettingsSectionItem.h"
#import "../YouTubeHeader/YTSettingsSectionItemManager.h"
#import "../YouTubeHeader/YTSettingsPickerViewController.h"
#import "../YouTubeHeader/YTUIUtils.h"
#import "../YouTubeHeader/YTIMenuConditionalServiceItemRenderer.h"
#import "../YouTubeHeader/YTToastResponderEvent.h"
#import "../YouTubeHeader/YTHUDSnackbarMessage.h"
#import "../YouTubeHeader/YTPageStyleController.h"
#import "../YouTubeHeader/ASCollectionElement.h"
#import "../YouTubeHeader/ASCollectionView.h"
#import "../YouTubeHeader/ELMNodeController.h"

@interface YTIPivotBarIconOnlyItemRenderer (YTLNavigation)
@property (nonatomic, strong) YTICommand *navigationEndpoint;
@property (nonatomic) int32_t navigationType;
@end

@interface YTIPivotBarSupportedRenderers (YTLIconOnlyItem)
- (void)setPivotBarIconOnlyItemRenderer:(YTIPivotBarIconOnlyItemRenderer *)renderer;
@end

@interface YTHomeTabsViewController : UIViewController
- (NSUInteger)indexOfTabWithIdentifier:(NSString *)identifier;
- (NSUInteger)tabsCount;
- (void)didTouchTitleAtIndex:(NSUInteger)index;
@end

@interface GOOHUDMessage (YTLDownloadToast)
@property (nonatomic, copy) NSString *accessibilityLabel;
@property (nonatomic, copy) NSString *category;
@property (nonatomic) NSTimeInterval duration;
@end

@interface YTHUDSnackbarMessage (YTLDownloadToast)
- (instancetype)initWithContentView:(UIView *)contentView messageViewClass:(Class)messageViewClass;
@end

@interface GOOHUDManager : NSObject
+ (void)showMessage:(GOOHUDMessage *)message;
+ (void)dismissAndCallCompletionBlocksWithCategory:(NSString *)category;
@end
