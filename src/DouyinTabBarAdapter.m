#import "DouyinTabBarAdapter.h"
#import "SwizzleHelper.h"
#import <objc/message.h>
#import <objc/runtime.h>

NSString * const DLGConfigEnabledKey   = @"com.dlg.enabled";
NSString * const DLGConfigThemeModeKey = @"com.dlg.themeMode";

static const void *kDLGNativeTabBarKey    = &kDLGNativeTabBarKey;
static const void *kDLGNativeDelegateKey  = &kDLGNativeDelegateKey;
static const void *kDLGSavedStateKey      = &kDLGSavedStateKey;
static const void *kDLGLastNormalIdxKey   = &kDLGLastNormalIdxKey;
static const void *kDLGLastObservedVCKey  = &kDLGLastObservedVCKey;
static const void *kDLGInitSyncDoneKey    = &kDLGInitSyncDoneKey;

static void (*gOrigLayoutSubviews)(UIView *, SEL) = NULL;
static void (*gOrigSwitchLightModeDouble)(UIView *, SEL, double, id) = NULL;
static void (*gOrigSwitchLightModeFloat)(UIView *, SEL, float, id) = NULL;
static void (*gOrigSetBgImagesHidden)(UIView *, SEL, BOOL) = NULL;

static BOOL DLG_IsEnabled(void) {
    id val = [[NSUserDefaults standardUserDefaults] objectForKey:DLGConfigEnabledKey];
    return val ? [val boolValue] : YES;
}

static NSInteger DLG_ThemeModeOverride(void) {
    id val = [[NSUserDefaults standardUserDefaults] objectForKey:DLGConfigThemeModeKey];
    return val ? [val integerValue] : 0;
}

static UITabBarController *DLG_FindOwningTabBarController(UIView *bar) {
    UIResponder *r = bar.nextResponder;
    NSUInteger steps = 0;
    while (r && steps < 12) {
        if ([r isKindOfClass:[UITabBarController class]]) {
            return (UITabBarController *)r;
        }
        r = r.nextResponder;
        steps++;
    }
    return nil;
}

static void DLG_SaveViewState(UIView *hostBar, UIView *target) {
    if (!hostBar || !target) return;
    NSMapTable<UIView *, NSDictionary *> *saved = objc_getAssociatedObject(hostBar, kDLGSavedStateKey);
    if (!saved) {
        saved = [NSMapTable weakToStrongObjectsMapTable];
        objc_setAssociatedObject(hostBar, kDLGSavedStateKey, saved, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if ([saved objectForKey:target]) return;

    [saved setObject:@{
        @"bg": target.backgroundColor ?: (id)[NSNull null],
        @"layerBg": target.layer.backgroundColor ? (id)[UIColor colorWithCGColor:target.layer.backgroundColor] : (id)[NSNull null],
        @"opaque": @(target.opaque),
        @"alpha": @(target.alpha),
        @"hidden": @(target.hidden),
        @"ui": @(target.userInteractionEnabled),
    } forKey:target];
}

static void DLG_RestoreViewStates(UIView *hostBar) {
    NSMapTable<UIView *, NSDictionary *> *saved = objc_getAssociatedObject(hostBar, kDLGSavedStateKey);
    if (!saved) return;
    for (UIView *v in saved) {
        NSDictionary *entry = [saved objectForKey:v];
        if (!entry) continue;
        id bg = entry[@"bg"];
        v.backgroundColor = (bg == [NSNull null]) ? nil : (UIColor *)bg;
        id layerBg = entry[@"layerBg"];
        v.layer.backgroundColor = (layerBg == [NSNull null]) ? NULL : ((UIColor *)layerBg).CGColor;
        v.opaque = [entry[@"opaque"] boolValue];
        v.alpha = [entry[@"alpha"] doubleValue];
        v.hidden = [entry[@"hidden"] boolValue];
        v.userInteractionEnabled = [entry[@"ui"] boolValue];
    }
    objc_setAssociatedObject(hostBar, kDLGSavedStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if (gOrigSetBgImagesHidden) {
        gOrigSetBgImagesHidden(hostBar, NSSelectorFromString(@"setBackgroundImagesHidden:"), NO);
    }
}

static void DLG_RemoveAdapterFromBar(UIView *bar) {
    UITabBar *nativeBar = objc_getAssociatedObject(bar, kDLGNativeTabBarKey);
    if (nativeBar) {
        [nativeBar removeFromSuperview];
        objc_setAssociatedObject(bar, kDLGNativeTabBarKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kDLGNativeDelegateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    DLG_RestoreViewStates(bar);
}

static void DLG_ForceHideBackdropView(UIView *hostBar, UIView *target) {
    if (!target || target == hostBar || target.tag == DLGNativeTabBarTag) return;
    DLG_SaveViewState(hostBar, target);
    target.opaque = NO;
    target.backgroundColor = [UIColor clearColor];
    target.layer.backgroundColor = NULL;
    target.hidden = YES;
    target.alpha = 0.0;
    target.userInteractionEnabled = NO;
}

static void DLG_NeutralizeExternalBackdrops(UIView *bar) {
    UIView *parent = bar.superview;
    if (!parent) return;

    Class fakeCls = NSClassFromString(@"AWEFakeTabBar");
    Class wrapperCls = NSClassFromString(@"UIKit._UITabBarContainerWrapperView")
                    ?: NSClassFromString(@"_UITabBarContainerWrapperView");

    // 1. 清理同级中可能垫在 AWENormalModeTabBar 下方的 AWEFakeTabBar 和系统容器包装视图背景
    for (UIView *sib in parent.subviews) {
        if (sib == bar || sib.tag == DLGNativeTabBarTag) continue;
        if (fakeCls && [sib isKindOfClass:fakeCls]) {
            DLG_ForceHideBackdropView(bar, sib);
            continue;
        }
        NSString *clsName = NSStringFromClass([sib class]);
        if ((wrapperCls && [sib isKindOfClass:wrapperCls]) ||
            [clsName containsString:@"_UITabBarContainerWrapperView"]) {
            DLG_SaveViewState(bar, sib);
            sib.opaque = NO;
            sib.backgroundColor = [UIColor clearColor];
            sib.layer.backgroundColor = NULL;
            // 仅隐藏不含交互控件且覆盖底部区域的纯背景子视图
            for (UIView *csub in sib.subviews) {
                NSString *cName = NSStringFromClass([csub class]);
                if ([cName containsString:@"Background"] || [cName containsString:@"Backdrop"]) {
                    DLG_ForceHideBackdropView(bar, csub);
                }
            }
        }
    }

    // 2. 在 window 范围内查找可能独立挂载的 AWEFakeTabBar（仅隐藏与底栏位置重合的实例）
    UIWindow *win = bar.window;
    if (win && fakeCls) {
        CGRect barInWin = [bar convertRect:bar.bounds toView:win];
        NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:parent];
        NSUInteger visited = 0;
        while (q.count > 0 && visited < 250) {
            UIView *v = q.firstObject;
            [q removeObjectAtIndex:0];
            visited++;
            if (v == bar || v.tag == DLGNativeTabBarTag || v.hidden) continue;
            if ([v isKindOfClass:fakeCls]) {
                CGRect vf = [v convertRect:v.bounds toView:win];
                if (CGRectIntersectsRect(vf, barInWin)) {
                    DLG_ForceHideBackdropView(bar, v);
                }
                continue;
            }
            if (v.subviews.count > 0 && v.subviews.count <= 16) {
                [q addObjectsFromArray:v.subviews];
            }
        }
    }
}

static void DLG_HideOriginalSubviews(UIView *bar) {
    DLG_SaveViewState(bar, bar);
    bar.opaque = NO;
    bar.backgroundColor = [UIColor clearColor];
    bar.layer.backgroundColor = NULL;
    bar.clipsToBounds = NO;

    // 清理 AWENormalModeTabBar 自身（UITabBar 子类）可能绘制的默认背景/分割线
    if ([bar isKindOfClass:[UITabBar class]]) {
        UITabBar *hostTB = (UITabBar *)bar;
        hostTB.barTintColor = nil;
        hostTB.backgroundImage = [[UIImage alloc] init];
        hostTB.shadowImage = [[UIImage alloc] init];
        UITabBarAppearance *clearApp = [[UITabBarAppearance alloc] init];
        [clearApp configureWithTransparentBackground];
        hostTB.standardAppearance = clearApp;
        hostTB.scrollEdgeAppearance = clearApp;
    }

    if (gOrigSetBgImagesHidden) {
        gOrigSetBgImagesHidden(bar, NSSelectorFromString(@"setBackgroundImagesHidden:"), YES);
    }

    // 显式隐藏宿主属性里的深浅色背景图和皮肤容器
    NSArray<NSString *> *bgKeys = @[@"darkBackgroundImageView", @"lightBackgroundImageView", @"skinContainerView"];
    for (NSString *key in bgKeys) {
        @try {
            if ([bar respondsToSelector:NSSelectorFromString(key)]) {
                id obj = [bar valueForKey:key];
                if ([obj isKindOfClass:[UIView class]]) {
                    DLG_ForceHideBackdropView(bar, (UIView *)obj);
                }
            }
        } @catch (NSException * __unused ex) {
        }
    }

    // 隐藏所有原生子视图（白底 UIView、空 _UITabBarItemPlatterView、皮肤容器、5 个旧按钮等），只保留我们的 nativeBar
    for (UIView *sub in bar.subviews) {
        if (sub.tag == DLGNativeTabBarTag) continue;
        DLG_ForceHideBackdropView(bar, sub);
    }

    DLG_NeutralizeExternalBackdrops(bar);
}

static NSArray<UIView *> *DLG_OrderedTabButtons(UIView *bar) {
    Class genCls = NSClassFromString(@"AWENormalModeTabBarGeneralButton");
    Class plusCls = NSClassFromString(@"AWENormalModeTabBarGeneralPlusButton");

    @try {
        SEL sel = NSSelectorFromString(@"tabBarButtons");
        if ([bar respondsToSelector:sel]) {
            id arr = [bar valueForKey:@"tabBarButtons"];
            if ([arr isKindOfClass:[NSArray class]] && [(NSArray *)arr count] > 0) {
                NSMutableArray<UIView *> *filtered = [NSMutableArray array];
                for (id item in (NSArray *)arr) {
                    if ([item isKindOfClass:[UIView class]]) {
                        [filtered addObject:(UIView *)item];
                    }
                }
                if (filtered.count > 0) return filtered;
            }
        }
    } @catch (NSException * __unused ex) {
    }

    NSMutableArray<UIView *> *found = [NSMutableArray array];
    for (UIView *sub in bar.subviews) {
        if ((genCls && [sub isKindOfClass:genCls]) ||
            (plusCls && [sub isKindOfClass:plusCls])) {
            [found addObject:sub];
        }
    }
    [found sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        if (a.frame.origin.x < b.frame.origin.x) return NSOrderedAscending;
        if (a.frame.origin.x > b.frame.origin.x) return NSOrderedDescending;
        return NSOrderedSame;
    }];
    return found;
}

static BOOL DLG_IsPlusButton(UIView *btn) {
    Class plusCls = NSClassFromString(@"AWENormalModeTabBarGeneralPlusButton");
    return plusCls && [btn isKindOfClass:plusCls];
}

static NSString *DLG_FirstLabelText(UIView *view) {
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *lbl = (UILabel *)view;
        if (lbl.text.length > 0) return lbl.text;
        if (lbl.attributedText.string.length > 0) return lbl.attributedText.string;
    }
    for (UIView *sub in view.subviews) {
        NSString *t = DLG_FirstLabelText(sub);
        if (t.length > 0) return t;
    }
    return nil;
}

static UIImage *DLG_ExtractPlusImage(UIView *plusBtn) {
    for (UIView *sub in plusBtn.subviews) {
        if ([sub isKindOfClass:[UIImageView class]]) {
            UIImage *src = ((UIImageView *)sub).image;
            if (!src || src.size.width <= 0.1 || src.size.height <= 0.1) continue;
            CGSize target = CGSizeMake(40.0, 26.0);
            CGFloat scale = MIN(target.width / src.size.width, target.height / src.size.height);
            CGSize drawSize = CGSizeMake(src.size.width * scale, src.size.height * scale);
            CGRect drawRect = CGRectMake((target.width - drawSize.width) * 0.5,
                                         (target.height - drawSize.height) * 0.5,
                                         drawSize.width,
                                         drawSize.height);
            UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
            fmt.opaque = NO;
            fmt.scale = 0.0;
            UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:target format:fmt];
            UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull __unused ctx) {
                [src drawInRect:drawRect];
            }];
            return [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
        }
    }
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:24.0
                                                                                      weight:UIImageSymbolWeightSemibold];
    return [UIImage systemImageNamed:@"plus.rectangle.fill" withConfiguration:cfg];
}

static NSString *DLG_ReadBadgeValue(UIView *button) {
    Class badgeCls = NSClassFromString(@"DUXBadge");
    if (!badgeCls) return nil;

    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:button];
    while (queue.count > 0) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        if ([v isKindOfClass:badgeCls]) {
            if (v.hidden || v.alpha <= 0.05 || v.bounds.size.width <= 1.0) continue;
            NSString *txt = DLG_FirstLabelText(v);
            return (txt.length > 0) ? txt : @" ";
        }
        if (v != button && v.hidden) continue;
        [queue addObjectsFromArray:v.subviews];
    }
    return nil;
}

static UIImage *DLG_SymbolForDouyinTabTitle(NSString *title, BOOL selected) {
    NSString *name = @"circle";
    if ([title containsString:@"首页"]) {
        name = selected ? @"house.fill" : @"house";
    } else if ([title containsString:@"朋友"]) {
        name = selected ? @"person.2.fill" : @"person.2";
    } else if ([title containsString:@"消息"]) {
        name = selected ? @"message.fill" : @"message";
    } else if ([title containsString:@"我"]) {
        name = selected ? @"person.fill" : @"person";
    } else if ([title containsString:@"商城"] || [title containsString:@"团购"]) {
        name = selected ? @"bag.fill" : @"bag";
    } else if ([title containsString:@"推荐"]) {
        name = selected ? @"play.rectangle.fill" : @"play.rectangle";
    }
    return [UIImage systemImageNamed:name];
}

static BOOL DLG_ResolveIsLightMode(UIView *bar, double progressOverride) {
    NSInteger modeOverride = DLG_ThemeModeOverride();
    if (modeOverride == 1) return NO;
    if (modeOverride == 2) return YES;

    double progress = progressOverride;
    if (progress < 0.0) {
        progress = 0.0;
        @try {
            SEL sel = NSSelectorFromString(@"awe_lightModeProgress");
            if ([bar respondsToSelector:sel]) {
                id val = [bar valueForKey:@"awe_lightModeProgress"];
                if ([val respondsToSelector:@selector(doubleValue)]) {
                    progress = [val doubleValue];
                }
            }
        } @catch (NSException * __unused ex) {
        }
    }
    return progress >= 0.5;
}

static void DLG_ApplyThemeToNativeTabBar(UIView *hostBar, UITabBar *nativeBar, double progressOverride) {
    BOOL isLight = DLG_ResolveIsLightMode(hostBar, progressOverride);
    if (isLight) {
        nativeBar.overrideUserInterfaceStyle = UIUserInterfaceStyleLight;
        nativeBar.tintColor = [UIColor blackColor];
        nativeBar.unselectedItemTintColor = [[UIColor blackColor] colorWithAlphaComponent:0.55];
    } else {
        nativeBar.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        nativeBar.tintColor = [UIColor whiteColor];
        nativeBar.unselectedItemTintColor = [[UIColor whiteColor] colorWithAlphaComponent:0.68];
    }
}

static BOOL DLG_InvokeControlEventIfPresent(UIControl *ctrl, UIControlEvents event) {
    BOOL fired = NO;
    for (id target in ctrl.allTargets) {
        NSArray<NSString *> *actions = [ctrl actionsForTarget:target forControlEvent:event];
        for (NSString *actName in actions) {
            SEL sel = NSSelectorFromString(actName);
            if (sel && [target respondsToSelector:sel]) {
                NSMethodSignature *sig = [target methodSignatureForSelector:sel];
                if (!sig) continue;
                if (sig.numberOfArguments == 2) {
                    ((void (*)(id, SEL))objc_msgSend)(target, sel);
                    fired = YES;
                } else if (sig.numberOfArguments >= 3) {
                    ((void (*)(id, SEL, id))objc_msgSend)(target, sel, ctrl);
                    fired = YES;
                }
            }
        }
    }
    return fired;
}

static void DLG_InvokeNonAnalyticsGestures(UIView *btn) {
    for (UIGestureRecognizer *gr in btn.gestureRecognizers) {
        if (![gr isKindOfClass:[UITapGestureRecognizer class]]) continue;
        @try {
            Ivar targetsIvar = class_getInstanceVariable([UIGestureRecognizer class], "_targets");
            if (!targetsIvar) continue;
            id targets = object_getIvar(gr, targetsIvar);
            if (![targets isKindOfClass:[NSArray class]]) continue;
            for (id container in (NSArray *)targets) {
                Ivar tIvar = class_getInstanceVariable([container class], "_target");
                Ivar aIvar = class_getInstanceVariable([container class], "_action");
                if (!tIvar || !aIvar) continue;
                id target = object_getIvar(container, tIvar);
                ptrdiff_t offset = ivar_getOffset(aIvar);
                SEL action = *(SEL *)((const char *)(__bridge const void *)container + offset);
                if (!target || !action) continue;
                NSString *tName = NSStringFromClass([target class]);
                NSString *aName = NSStringFromSelector(action);
                // 跳过埋点/悬停/系统选择手势
                if ([tName hasPrefix:@"BST"] ||
                    [aName containsString:@"UITracker"] ||
                    [tName containsString:@"Pointer"] ||
                    [tName containsString:@"_UISelectionInteraction"]) {
                    continue;
                }
                if ([target respondsToSelector:action]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(target, action, gr);
                }
            }
        } @catch (NSException * __unused ex) {
        }
    }
}

static NSInteger DLG_MappedVCIndexForButton(UITabBarController *tbc, NSArray<UIView *> *buttons, NSInteger tappedIdx) {
    if (!tbc || tbc.viewControllers.count == 0) return NSNotFound;
    if (tbc.viewControllers.count == buttons.count) return tappedIdx;

    NSInteger nonPlusOrdinal = 0;
    for (NSInteger i = 0; i < tappedIdx && i < (NSInteger)buttons.count; i++) {
        if (!DLG_IsPlusButton(buttons[i])) nonPlusOrdinal++;
    }
    if (nonPlusOrdinal >= 0 && nonPlusOrdinal < (NSInteger)tbc.viewControllers.count) {
        return nonPlusOrdinal;
    }
    return NSNotFound;
}

static void DLG_TriggerDouyinButton(UIView *hostBar, UIView *btn, NSArray<UIView *> *buttons, NSInteger tappedIdx) {
    if (DLG_IsPlusButton(btn)) {
        if ([btn isKindOfClass:[UIControl class]]) {
            UIControl *ctrl = (UIControl *)btn;
            if (DLG_InvokeControlEventIfPresent(ctrl, UIControlEventTouchUpInside)) return;
            if (DLG_InvokeControlEventIfPresent(ctrl, UIControlEventTouchDown)) return;
        }
        SEL clickSel = NSSelectorFromString(@"buttonClicked");
        if ([btn respondsToSelector:clickSel]) {
            ((void (*)(id, SEL))objc_msgSend)(btn, clickSel);
        }
        return;
    }

    UITabBarController *tbc = DLG_FindOwningTabBarController(hostBar);
    NSUInteger prevVCIdx = tbc ? tbc.selectedIndex : NSNotFound;

    // 1. 按优先级尝试 UIControl 的实际单事件目标（避免 allControlEvents 组合掩码导致 actionsForTarget 返回空）
    if ([btn isKindOfClass:[UIControl class]]) {
        UIControl *ctrl = (UIControl *)btn;
        BOOL firedUp = DLG_InvokeControlEventIfPresent(ctrl, UIControlEventTouchUpInside);
        if (!firedUp || (tbc && tbc.selectedIndex == prevVCIdx)) {
            DLG_InvokeControlEventIfPresent(ctrl, UIControlEventTouchDown);
        }
        if (tbc && tbc.selectedIndex != prevVCIdx) {
            objc_setAssociatedObject(hostBar, kDLGLastObservedVCKey, @(tbc.selectedIndex), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
    }

    // 2. 尝试非埋点的 UITapGestureRecognizer
    DLG_InvokeNonAnalyticsGestures(btn);
    if (tbc && tbc.selectedIndex != prevVCIdx) {
        objc_setAssociatedObject(hostBar, kDLGLastObservedVCKey, @(tbc.selectedIndex), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    // 3. 兜底：直接通过 AWENormalModeTabBarController 切换 selectedIndex（并记录最新值防止被同步回弹）
    if (tbc) {
        NSInteger targetVCIdx = DLG_MappedVCIndexForButton(tbc, buttons, tappedIdx);
        if (targetVCIdx != NSNotFound && targetVCIdx >= 0 && targetVCIdx < (NSInteger)tbc.viewControllers.count) {
            tbc.selectedIndex = (NSUInteger)targetVCIdx;
            objc_setAssociatedObject(hostBar, kDLGLastObservedVCKey, @(tbc.selectedIndex), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static NSInteger DLG_MappedButtonIndexForTBC(UITabBarController *tbc, NSArray<UIView *> *buttons) {
    if (!tbc || buttons.count == 0) return 0;
    NSUInteger vcIdx = tbc.selectedIndex;
    if (tbc.viewControllers.count == buttons.count && vcIdx < buttons.count) {
        return (NSInteger)vcIdx;
    }
    NSUInteger nonPlus = 0;
    for (NSUInteger i = 0; i < buttons.count; i++) {
        if (DLG_IsPlusButton(buttons[i])) continue;
        if (nonPlus == vcIdx) return (NSInteger)i;
        nonPlus++;
    }
    return 0;
}

static void DLG_ApplyAdapterToBar(UIView *bar);

static void DLG_ScheduleSync(UIView *bar, const double *delays, size_t count) {
    __weak UIView *weakBar = bar;
    for (size_t i = 0; i < count; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            UIView *b = weakBar;
            if (b && DLG_IsEnabled()) {
                DLG_ApplyAdapterToBar(b);
            }
        });
    }
}

@interface DLGNativeTabBarDelegate : NSObject <UITabBarDelegate>
@property (nonatomic, weak) UIView *hostBar;
@end

@implementation DLGNativeTabBarDelegate
- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item {
    UIView *hostBar = self.hostBar;
    if (!hostBar) return;

    NSArray<UIView *> *buttons = DLG_OrderedTabButtons(hostBar);
    NSInteger idx = item.tag;
    if (idx < 0 || idx >= (NSInteger)buttons.count) return;

    UIView *targetBtn = buttons[idx];
    if (DLG_IsPlusButton(targetBtn)) {
        NSNumber *lastIdx = objc_getAssociatedObject(hostBar, kDLGLastNormalIdxKey);
        NSInteger restore = lastIdx ? [lastIdx integerValue] : 0;
        if (restore >= 0 && restore < (NSInteger)tabBar.items.count) {
            tabBar.selectedItem = tabBar.items[restore];
        }
        DLG_TriggerDouyinButton(hostBar, targetBtn, buttons, idx);
        return;
    }

    objc_setAssociatedObject(hostBar, kDLGLastNormalIdxKey, @(idx), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DLG_TriggerDouyinButton(hostBar, targetBtn, buttons, idx);

    static const double postTapDelays[2] = { 0.15, 0.45 };
    DLG_ScheduleSync(hostBar, postTapDelays, 2);
}
@end

static void DLG_ApplyAdapterToBar(UIView *bar) {
    if (!bar || bar.bounds.size.width <= 40.0 || bar.bounds.size.height <= 20.0) {
        return;
    }

    if (!DLG_IsEnabled()) {
        DLG_RemoveAdapterFromBar(bar);
        return;
    }

    DLG_HideOriginalSubviews(bar);

    UITabBar *nativeBar = objc_getAssociatedObject(bar, kDLGNativeTabBarKey);
    DLGNativeTabBarDelegate *delegate = objc_getAssociatedObject(bar, kDLGNativeDelegateKey);

    if (!nativeBar) {
        nativeBar = [[UITabBar alloc] initWithFrame:bar.bounds];
        nativeBar.tag = DLGNativeTabBarTag;
        nativeBar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        nativeBar.opaque = NO;
        nativeBar.backgroundColor = nil;
        nativeBar.layer.backgroundColor = NULL;
        nativeBar.barTintColor = nil;
        nativeBar.translucent = YES;
        nativeBar.clipsToBounds = NO;
        nativeBar.userInteractionEnabled = YES;

        delegate = [[DLGNativeTabBarDelegate alloc] init];
        delegate.hostBar = bar;
        nativeBar.delegate = delegate;

        objc_setAssociatedObject(bar, kDLGNativeTabBarKey, nativeBar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kDLGNativeDelegateKey, delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [bar addSubview:nativeBar];
    } else {
        delegate.hostBar = bar;
        nativeBar.opaque = NO;
        nativeBar.backgroundColor = nil;
        nativeBar.layer.backgroundColor = NULL;
        nativeBar.userInteractionEnabled = YES;
        if (bar.subviews.lastObject != nativeBar) {
            [bar bringSubviewToFront:nativeBar];
        }
    }

    nativeBar.frame = bar.bounds;
    DLG_ApplyThemeToNativeTabBar(bar, nativeBar, -1.0);

    if (!objc_getAssociatedObject(bar, kDLGInitSyncDoneKey)) {
        objc_setAssociatedObject(bar, kDLGInitSyncDoneKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        static const double startupDelays[3] = { 0.40, 1.20, 2.80 };
        DLG_ScheduleSync(bar, startupDelays, 3);
    }

    NSArray<UIView *> *buttons = DLG_OrderedTabButtons(bar);
    if (buttons.count == 0) return;

    UIColor *badgeRed = [UIColor colorWithRed:254.0/255.0 green:44.0/255.0 blue:85.0/255.0 alpha:1.0];
    UITabBarController *tbc = DLG_FindOwningTabBarController(bar);
    NSInteger syncedBtnIdx = DLG_MappedButtonIndexForTBC(tbc, buttons);

    if (nativeBar.items.count != buttons.count) {
        NSMutableArray<UITabBarItem *> *items = [NSMutableArray arrayWithCapacity:buttons.count];
        for (NSUInteger i = 0; i < buttons.count; i++) {
            UIView *btn = buttons[i];
            UITabBarItem *item = nil;
            if (DLG_IsPlusButton(btn)) {
                UIImage *plusImg = DLG_ExtractPlusImage(btn);
                item = [[UITabBarItem alloc] initWithTitle:nil image:plusImg selectedImage:plusImg];
                item.imageInsets = UIEdgeInsetsMake(5.0, 0.0, -5.0, 0.0);
            } else {
                NSString *title = DLG_FirstLabelText(btn) ?: @"";
                item = [[UITabBarItem alloc] initWithTitle:title
                                                     image:DLG_SymbolForDouyinTabTitle(title, NO)
                                             selectedImage:DLG_SymbolForDouyinTabTitle(title, YES)];
                item.badgeColor = badgeRed;
                item.badgeValue = DLG_ReadBadgeValue(btn);
            }
            item.tag = (NSInteger)i;
            [items addObject:item];
        }
        [nativeBar setItems:items animated:NO];
        if (syncedBtnIdx >= 0 && syncedBtnIdx < (NSInteger)items.count) {
            nativeBar.selectedItem = items[syncedBtnIdx];
            objc_setAssociatedObject(bar, kDLGLastNormalIdxKey, @(syncedBtnIdx), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        if (tbc) {
            objc_setAssociatedObject(bar, kDLGLastObservedVCKey, @(tbc.selectedIndex), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }

    for (NSUInteger i = 0; i < buttons.count && i < nativeBar.items.count; i++) {
        UIView *btn = buttons[i];
        UITabBarItem *item = nativeBar.items[i];
        if (DLG_IsPlusButton(btn)) continue;

        NSString *title = DLG_FirstLabelText(btn);
        if (title.length > 0 && ![item.title isEqualToString:title]) {
            item.title = title;
            item.image = DLG_SymbolForDouyinTabTitle(title, NO);
            item.selectedImage = DLG_SymbolForDouyinTabTitle(title, YES);
        }
        item.badgeColor = badgeRed;
        NSString *badge = DLG_ReadBadgeValue(btn);
        if ((item.badgeValue != badge) && ![item.badgeValue isEqualToString:badge]) {
            item.badgeValue = badge;
        }
    }

    // 仅当宿主 tbc.selectedIndex 相对上次观测值真正变化时才反向同步，避免把用户刚点击的 Tab 错误拉回 index 0
    if (tbc) {
        NSNumber *lastObs = objc_getAssociatedObject(bar, kDLGLastObservedVCKey);
        if (!lastObs || [lastObs unsignedIntegerValue] != tbc.selectedIndex) {
            objc_setAssociatedObject(bar, kDLGLastObservedVCKey, @(tbc.selectedIndex), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            if (syncedBtnIdx >= 0 && syncedBtnIdx < (NSInteger)nativeBar.items.count &&
                !DLG_IsPlusButton(buttons[syncedBtnIdx])) {
                UITabBarItem *targetItem = nativeBar.items[syncedBtnIdx];
                if (nativeBar.selectedItem != targetItem) {
                    nativeBar.selectedItem = targetItem;
                    objc_setAssociatedObject(bar, kDLGLastNormalIdxKey, @(syncedBtnIdx), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                }
            }
        }
    }
}

static void hook_layoutSubviews(UIView *self, SEL _cmd) {
    if (gOrigLayoutSubviews) {
        gOrigLayoutSubviews(self, _cmd);
    }
    DLG_ApplyAdapterToBar(self);
}

static void hook_setBackgroundImagesHidden(UIView *self, SEL _cmd, BOOL hidden) {
    if (gOrigSetBgImagesHidden) {
        gOrigSetBgImagesHidden(self, _cmd, DLG_IsEnabled() ? YES : hidden);
    }
}

static void hook_switchToLightModeDouble(UIView *self, SEL _cmd, double progress, id businessID) {
    if (gOrigSwitchLightModeDouble) {
        gOrigSwitchLightModeDouble(self, _cmd, progress, businessID);
    }
    if (!DLG_IsEnabled()) return;
    UITabBar *nativeBar = objc_getAssociatedObject(self, kDLGNativeTabBarKey);
    if (nativeBar) {
        DLG_ApplyThemeToNativeTabBar(self, nativeBar, progress);
    }
}

static void hook_switchToLightModeFloat(UIView *self, SEL _cmd, float progress, id businessID) {
    if (gOrigSwitchLightModeFloat) {
        gOrigSwitchLightModeFloat(self, _cmd, progress, businessID);
    }
    if (!DLG_IsEnabled()) return;
    UITabBar *nativeBar = objc_getAssociatedObject(self, kDLGNativeTabBarKey);
    if (nativeBar) {
        DLG_ApplyThemeToNativeTabBar(self, nativeBar, (double)progress);
    }
}

void DLG_InstallDouyinTabBarAdapter(void) {
    Class barCls = NSClassFromString(@"AWENormalModeTabBar");
    if (!barCls) return;

    IMP origLayout = NULL;
    if (DLG_SwizzleInstanceMethod(barCls, @selector(layoutSubviews), (IMP)hook_layoutSubviews, &origLayout)) {
        gOrigLayoutSubviews = (void (*)(UIView *, SEL))origLayout;
    }

    SEL bgHiddenSel = NSSelectorFromString(@"setBackgroundImagesHidden:");
    if (class_getInstanceMethod(barCls, bgHiddenSel)) {
        IMP origBg = NULL;
        if (DLG_SwizzleInstanceMethod(barCls, bgHiddenSel, (IMP)hook_setBackgroundImagesHidden, &origBg)) {
            gOrigSetBgImagesHidden = (void (*)(UIView *, SEL, BOOL))origBg;
        }
    }

    SEL switchSel = NSSelectorFromString(@"switchToLightModeWithProgress:businessID:");
    Method m = class_getInstanceMethod(barCls, switchSel);
    if (m && method_getNumberOfArguments(m) == 4) {
        char *argType = method_copyArgumentType(m, 2);
        if (argType && argType[0] == 'd') {
            IMP orig = NULL;
            if (DLG_SwizzleInstanceMethod(barCls, switchSel, (IMP)hook_switchToLightModeDouble, &orig)) {
                gOrigSwitchLightModeDouble = (void (*)(UIView *, SEL, double, id))orig;
            }
        } else if (argType && argType[0] == 'f') {
            IMP orig = NULL;
            if (DLG_SwizzleInstanceMethod(barCls, switchSel, (IMP)hook_switchToLightModeFloat, &orig)) {
                gOrigSwitchLightModeFloat = (void (*)(UIView *, SEL, float, id))orig;
            }
        }
        if (argType) free(argType);
    }
}

static void DLG_RefreshInView(UIView *view, Class barCls) {
    if (view.tag == DLGNativeTabBarTag) return;
    if (barCls && [view isKindOfClass:barCls]) {
        DLG_ApplyAdapterToBar(view);
        [view setNeedsLayout];
    }
    for (UIView *sub in view.subviews) {
        DLG_RefreshInView(sub, barCls);
    }
}

void DLG_RefreshAllDouyinTabBars(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        Class barCls = NSClassFromString(@"AWENormalModeTabBar");
        if (!barCls) return;
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:[UIWindowScene class]]) continue;
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                DLG_RefreshInView(w, barCls);
            }
        }
    });
}
