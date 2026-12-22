#import <UIKit/UIKit.h>
#import "ScoutOverlay.h"

/// 侦察阶段入口：不做任何猜测性 Hook，仅挂载一次性三指长按侦察面板，零崩溃风险。
__attribute__((constructor))
static void DouyinLiquidGlassInit(void) {
    @autoreleasepool {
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
