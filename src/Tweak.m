#import <UIKit/UIKit.h>
#import "DouyinTabBarAdapter.h"

__attribute__((constructor))
static void DouyinLiquidGlassInit(void) {
    @autoreleasepool {
        DLG_InstallDouyinTabBarAdapter();
    }
}
