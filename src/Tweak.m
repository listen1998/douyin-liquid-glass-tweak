#import <UIKit/UIKit.h>
#import "DouyinTabBarAdapter.h"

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
                        DLG_InstallDouyinTabBarAdapter();
                    }];
    }
}
