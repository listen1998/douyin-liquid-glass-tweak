#import <UIKit/UIKit.h>
#import "DouyinTabBarAdapter.h"
#import "ScoutOverlay.h"

/// 测试阶段入口：安装 AWENormalModeTabBar 原生 iOS 26 UITabBar 适配 + 临时三指调试面板。
__attribute__((constructor))
static void DouyinLiquidGlassInit(void) {
    @autoreleasepool {
        DLG_InstallDouyinTabBarAdapter();

        [[NSNotificationCenter defaultCenter]
            addObserverForName:UIApplicationDidFinishLaunchingNotification
                        object:nil
                         queue:[NSOperationQueue mainQueue]
                    usingBlock:^(NSNotification * _Nonnull note) {
                        (void)note;
                        DLG_InstallScoutOverlay();
                    }];
    }
}
