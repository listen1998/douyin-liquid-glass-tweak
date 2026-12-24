#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 标记本插件插入的原生 iOS 26 UITabBar，避免误隐藏或重复处理。
static const NSInteger DLGNativeTabBarTag = 2026031;

/// 运行时开关与明暗模式覆盖（测试阶段配合 ScoutOverlay 使用）。
extern NSString * const DLGConfigEnabledKey;     // BOOL, 默认 YES
extern NSString * const DLGConfigThemeModeKey;   // NSInteger: 0=自动跟随宿主, 1=强制深色, 2=强制浅色

/// 安装针对抖音 AWENormalModeTabBar 的原生 iOS 26 Liquid Glass 适配 Hook。
void DLG_InstallDouyinTabBarAdapter(void);

/// 立即刷新当前窗口中的 AWENormalModeTabBar 样式（切换开关/主题时调用）。
void DLG_RefreshAllDouyinTabBars(void);
NSString *DLG_LastLongPressLog(void);
NSString *DLG_ButtonDiagnostics(UIView *bar);

NS_ASSUME_NONNULL_END
