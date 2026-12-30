#import "SwizzleHelper.h"
#import <objc/runtime.h>

static BOOL DLG_SwizzleMethod(Class cls, SEL sel, IMP newIMP, IMP *outOrigIMP, BOOL isClassMethod) {
    if (!cls || !sel || !newIMP) return NO;

    Class targetClass = isClassMethod ? object_getClass((id)cls) : cls;
    if (!targetClass) return NO;

    Method method = isClassMethod
        ? class_getClassMethod(cls, sel)
        : class_getInstanceMethod(cls, sel);
    if (!method) return NO;

    IMP curIMP = method_getImplementation(method);
    if (curIMP == newIMP) {
        return NO;
    }
    if (outOrigIMP) {
        *outOrigIMP = curIMP;
    }

    const char *typeEncoding = method_getTypeEncoding(method);
    BOOL added = class_addMethod(targetClass, sel, newIMP, typeEncoding);
    if (!added) {
        class_replaceMethod(targetClass, sel, newIMP, typeEncoding);
    }
    return YES;
}

BOOL DLG_SwizzleInstanceMethod(Class cls, SEL sel, IMP newIMP, IMP *outOrigIMP) {
    return DLG_SwizzleMethod(cls, sel, newIMP, outOrigIMP, NO);
}

BOOL DLG_SwizzleClassMethod(Class cls, SEL sel, IMP newIMP, IMP *outOrigIMP) {
    return DLG_SwizzleMethod(cls, sel, newIMP, outOrigIMP, YES);
}
