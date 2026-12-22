#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 纯 ObjC Runtime Method Swizzling（零外部依赖，兼容非越狱无 JIT 自签环境）。
BOOL DLG_SwizzleInstanceMethod(Class cls, SEL sel, IMP newIMP, IMP _Nullable * _Nullable outOrigIMP);
BOOL DLG_SwizzleClassMethod(Class cls, SEL sel, IMP newIMP, IMP _Nullable * _Nullable outOrigIMP);

NS_ASSUME_NONNULL_END
