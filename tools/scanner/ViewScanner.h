#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// 安装轻量一次性侦察面板（三指长按 0.8s 弹出）。
/// 定版后删除 ScoutOverlay.{h,m} 即可得到零调试代码的精简 dylib。
void DLG_InstallScoutOverlay(void);

NS_ASSUME_NONNULL_END
