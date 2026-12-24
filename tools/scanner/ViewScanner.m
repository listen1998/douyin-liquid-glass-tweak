#import "ViewScanner.h"
// Standalone: config keys shared with tweak via NSUserDefaults only.
static const NSInteger DLGNativeTabBarTag = 2026031;
static NSString * const DLGConfigEnabledKey = @"com.dlg.enabled";
static NSString * const DLGConfigThemeModeKey = @"com.dlg.themeMode";
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static const void *kDLGGestureInstalledKey = &kDLGGestureInstalledKey;

static BOOL DLG_IsNativeLiquidGlassAvailable(void) {
    if (@available(iOS 26.0, *)) {
        Class cls = NSClassFromString(@"UIGlassEffect");
        return cls != nil && [cls respondsToSelector:@selector(effectWithStyle:)];
    }
    return NO;
}

static UIWindow *DLG_FindActiveKeyWindow(void) {
    UIWindow *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        UIWindowScene *ws = (UIWindowScene *)scene;
        if (ws.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *w in ws.windows) {
            if (w.isKeyWindow) return w;
            if (!fallback && !w.hidden) fallback = w;
        }
    }
    return fallback;
}

static UIViewController *DLG_TopViewController(UIViewController *root) {
    while (root.presentedViewController) {
        root = root.presentedViewController;
    }
    if ([root isKindOfClass:[UINavigationController class]]) {
        UINavigationController *nav = (UINavigationController *)root;
        if (nav.visibleViewController) return DLG_TopViewController(nav.visibleViewController);
    }
    if ([root isKindOfClass:[UITabBarController class]]) {
        UITabBarController *tab = (UITabBarController *)root;
        if (tab.selectedViewController) return DLG_TopViewController(tab.selectedViewController);
    }
    return root;
}

static NSString *DLG_DescribeColor(UIColor *color) {
    if (!color) return @"nil";
    CGFloat r = 0, g = 0, b = 0, a = 0;
    if ([color getRed:&r green:&g blue:&b alpha:&a]) {
        if (a <= 0.001) return @"clear";
        return [NSString stringWithFormat:@"#%02X%02X%02X(%.2f)",
                (int)(r * 255.0 + 0.5), (int)(g * 255.0 + 0.5), (int)(b * 255.0 + 0.5), a];
    }
    return [color description];
}

static UIViewController *DLG_OwningVC(UIView *view) {
    UIResponder *r = view.nextResponder;
    NSUInteger steps = 0;
    while (r && steps < 12) {
        if ([r isKindOfClass:[UIViewController class]]) {
            return (UIViewController *)r;
        }
        r = r.nextResponder;
        steps++;
    }
    return nil;
}

static NSString *DLG_DescribeSystemAndPlist(UIWindow *window) {
    NSDictionary *info = [NSBundle mainBundle].infoDictionary ?: @{};
    id compat = info[@"UIDesignRequiresCompatibility"];
    NSString *compatStr = compat ? [NSString stringWithFormat:@"%@", compat] : @"未设置(默认NO)";
    UIUserInterfaceStyle style = window.traitCollection.userInterfaceStyle;
    NSString *styleStr = (style == UIUserInterfaceStyleDark) ? @"Dark" :
                         (style == UIUserInterfaceStyleLight ? @"Light" : @"Unspecified");

    return [NSString stringWithFormat:
            @"=== App 与系统信息 ===\n"
            @"BundleID: %@\n"
            @"Version: %@ (build %@)\n"
            @"UIDesignRequiresCompatibility: %@\n"
            @"UIGlassEffect: %@\n"
            @"Screen: %.0fx%.0f safeTop=%.0f safeBottom=%.0f style=%@",
            info[@"CFBundleIdentifier"] ?: @"?",
            info[@"CFBundleShortVersionString"] ?: @"?",
            info[@"CFBundleVersion"] ?: @"?",
            compatStr,
            DLG_IsNativeLiquidGlassAvailable() ? @"可用" : @"不可用",
            window.bounds.size.width,
            window.bounds.size.height,
            window.safeAreaInsets.top,
            window.safeAreaInsets.bottom,
            styleStr];
}

static NSString *DLG_DescribeControlActions(UIControl *ctrl) {
    NSMutableArray<NSString *> *items = [NSMutableArray array];
    const UIControlEvents checks[] = {
        UIControlEventTouchDown,
        UIControlEventTouchUpInside,
        UIControlEventTouchUpOutside,
        UIControlEventPrimaryActionTriggered,
        UIControlEventValueChanged,
    };
    const char *names[] = { "down", "upIn", "upOut", "primary", "val" };
    for (id target in ctrl.allTargets) {
        for (size_t i = 0; i < sizeof(checks) / sizeof(checks[0]); i++) {
            NSArray<NSString *> *acts = [ctrl actionsForTarget:target forControlEvent:checks[i]];
            for (NSString *act in acts) {
                if (items.count >= 6) break;
                [items addObject:[NSString stringWithFormat:@"%s:%@.%@", names[i], NSStringFromClass([target class]), act]];
            }
        }
    }
    return items.count > 0 ? [NSString stringWithFormat:@" acts=[%@]", [items componentsJoinedByString:@","]] : @"";
}

static NSString *DLG_DescribeGestureTargets(UIView *view) {
    if (view.gestureRecognizers.count == 0) return @"";
    NSMutableArray<NSString *> *parts = [NSMutableArray array];
    for (UIGestureRecognizer *gr in view.gestureRecognizers) {
        @try {
            Ivar targetsIvar = class_getInstanceVariable([UIGestureRecognizer class], "_targets");
            if (!targetsIvar) continue;
            id targets = object_getIvar(gr, targetsIvar);
            if (![targets isKindOfClass:[NSArray class]]) continue;
            for (id container in (NSArray *)targets) {
                if (parts.count >= 3) break;
                Ivar tIvar = class_getInstanceVariable([container class], "_target");
                Ivar aIvar = class_getInstanceVariable([container class], "_action");
                if (!tIvar || !aIvar) continue;
                id target = object_getIvar(container, tIvar);
                ptrdiff_t offset = ivar_getOffset(aIvar);
                SEL action = *(SEL *)((const char *)(__bridge const void *)container + offset);
                if (target && action) {
                    [parts addObject:[NSString stringWithFormat:@"%@.%@",
                                      NSStringFromClass([target class]), NSStringFromSelector(action)]];
                }
            }
        } @catch (NSException * __unused ex) {
        }
    }
    return parts.count > 0
        ? [NSString stringWithFormat:@" gest=%lu[%@]", (unsigned long)view.gestureRecognizers.count, [parts componentsJoinedByString:@","]]
        : [NSString stringWithFormat:@" gest=%lu", (unsigned long)view.gestureRecognizers.count];
}

static void DLG_AppendViewTree(UIView *view,
                               UIView *root,
                               NSUInteger depth,
                               NSUInteger maxDepth,
                               NSUInteger maxLines,
                               NSMutableArray<NSString *> *outLines) {
    if (!view || outLines.count >= maxLines) return;

    NSMutableString *indent = [NSMutableString string];
    for (NSUInteger i = 0; i < depth; i++) [indent appendString:@"  "];

    CGRect f = [view convertRect:view.bounds toView:root];
    NSMutableString *extra = [NSMutableString string];
    if ([view isKindOfClass:[UIVisualEffectView class]]) {
        UIVisualEffect *eff = ((UIVisualEffectView *)view).effect;
        [extra appendFormat:@" eff=%@", eff ? NSStringFromClass([eff class]) : @"nil"];
    } else if ([view isKindOfClass:[UILabel class]]) {
        NSString *txt = ((UILabel *)view).text;
        if (txt.length > 0) [extra appendFormat:@" txt=\"%@\"", txt];
    } else if ([view isKindOfClass:[UIImageView class]]) {
        UIImage *img = ((UIImageView *)view).image;
        if (img) {
            [extra appendFormat:@" img=Y(%.0fx%.0f@%.0fx) cr=%.0f",
             img.size.width, img.size.height, img.scale, view.layer.cornerRadius];
        } else {
            [extra appendString:@" img=N"];
        }
    } else if ([view isKindOfClass:[UIControl class]]) {
        [extra appendString:@" ctrl"];
        [extra appendString:DLG_DescribeControlActions((UIControl *)view)];
    }
    [extra appendString:DLG_DescribeGestureTargets(view)];

    NSString *superName = (depth == 0 && view.superview)
        ? [NSString stringWithFormat:@" super=%@", NSStringFromClass([view.superview class])]
        : @"";

    [outLines addObject:[NSString stringWithFormat:@"%@%@%@ (x=%.0f y=%.0f w=%.0f h=%.0f) bg=%@ opq=%d clip=%d ui=%d a=%.2f%s%@ sub=%lu",
                         indent,
                         NSStringFromClass([view class]),
                         superName,
                         f.origin.x, f.origin.y, f.size.width, f.size.height,
                         DLG_DescribeColor(view.backgroundColor),
                         view.opaque ? 1 : 0,
                         view.clipsToBounds ? 1 : 0,
                         view.userInteractionEnabled ? 1 : 0,
                         view.alpha,
                         view.hidden ? " HID" : "",
                         extra,
                         (unsigned long)view.subviews.count]];

    if (depth >= maxDepth) return;
    for (UIView *sub in view.subviews) {
        DLG_AppendViewTree(sub, root, depth + 1, maxDepth, maxLines, outLines);
    }
}

static void DLG_AppendAncestorsAndSiblings(UIView *target, UIView *root, NSMutableArray<NSString *> *outLines) {
    if (!target || !target.superview) return;
    [outLines addObject:@"=== 父级与同级视图 ==="];

    UIView *parent = target.superview;
    NSUInteger bottomConstraints = 0;
    for (NSLayoutConstraint *c in parent.constraints) {
        if (!c.active) continue;
        if (c.firstAttribute == NSLayoutAttributeBottom || c.secondAttribute == NSLayoutAttributeBottom) {
            bottomConstraints++;
        }
    }

    NSUInteger sibCount = 0;
    for (UIView *sib in parent.subviews) {
        if (sibCount >= 8 && sib != target) continue;
        sibCount++;
        CGRect f = [sib convertRect:sib.bounds toView:root];
        NSString *mark = (sib == target) ? @" <-- TARGET" : @"";
        [outLines addObject:[NSString stringWithFormat:@"  sib: %@ (y=%.0f h=%.0f w=%.0f) bg=%@ opq=%d clip=%d al=%d sab=%.0f a=%.2f%s%@",
                             NSStringFromClass([sib class]),
                             f.origin.y, f.size.height, f.size.width,
                             DLG_DescribeColor(sib.backgroundColor),
                             sib.opaque ? 1 : 0,
                             sib.clipsToBounds ? 1 : 0,
                             sib.translatesAutoresizingMaskIntoConstraints ? 0 : 1,
                             sib.safeAreaInsets.bottom,
                             sib.alpha,
                             sib.hidden ? " HID" : "",
                             mark]];
        if (sib != target && f.size.width >= parent.bounds.size.width * 0.9 && sib.subviews.count > 0) {
            NSUInteger shown = 0;
            for (UIView *csub in sib.subviews) {
                if (shown >= 3) break;
                CGRect cf = [csub convertRect:csub.bounds toView:root];
                UIViewController *cvc = DLG_OwningVC(csub);
                [outLines addObject:[NSString stringWithFormat:@"    sib> %@ (y=%.0f h=%.0f w=%.0f) bg=%@ sab=%.0f vc=%@ asab=%.0f",
                                     NSStringFromClass([csub class]),
                                     cf.origin.y, cf.size.height, cf.size.width,
                                     DLG_DescribeColor(csub.backgroundColor),
                                     csub.safeAreaInsets.bottom,
                                     cvc ? NSStringFromClass([cvc class]) : @"nil",
                                     cvc ? cvc.additionalSafeAreaInsets.bottom : 0.0]];
                shown++;
            }
        }
    }

    UIViewController *owner = DLG_OwningVC(target);
    [outLines addObject:[NSString stringWithFormat:@"  ownerVC=%@ asab=%.0f parent.sab=%.0f bottomConstraints=%lu",
                         owner ? NSStringFromClass([owner class]) : @"nil",
                         owner ? owner.additionalSafeAreaInsets.bottom : 0.0,
                         parent.safeAreaInsets.bottom,
                         (unsigned long)bottomConstraints]];

    UIView *cur = parent;
    NSUInteger level = 1;
    while (cur && level <= 5) {
        CGRect f = [cur convertRect:cur.bounds toView:root];
        [outLines addObject:[NSString stringWithFormat:@"  up%lu: %@ (y=%.0f h=%.0f w=%.0f) bg=%@ opq=%d",
                             (unsigned long)level,
                             NSStringFromClass([cur class]),
                             f.origin.y, f.size.height, f.size.width,
                             DLG_DescribeColor(cur.backgroundColor),
                             cur.opaque ? 1 : 0]];
        cur = cur.superview;
        level++;
    }
}

static NSString *DLG_DumpFilteredClassInfo(Class cls) {
    if (!cls) return @"类为空";
    NSArray<NSString *> *kws = @[
        @"bar", @"tab", @"item", @"index", @"select", @"theme", @"dark", @"light",
        @"style", @"hidden", @"alpha", @"height", @"click", @"tap", @"plus",
        @"publish", @"shoot", @"badge", @"reddot", @"delegate", @"stack", @"container"
    ];
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    Class superCls = class_getSuperclass(cls);
    [lines addObject:[NSString stringWithFormat:@"=== 类结构: %@ : %@ ===",
                      NSStringFromClass(cls), superCls ? NSStringFromClass(superCls) : @"nil"]];

    unsigned int pCount = 0;
    objc_property_t *props = class_copyPropertyList(cls, &pCount);
    for (unsigned int i = 0; i < pCount; i++) {
        NSString *name = [NSString stringWithUTF8String:property_getName(props[i])];
        NSString *low = name.lowercaseString;
        for (NSString *kw in kws) {
            if ([low containsString:kw]) {
                [lines addObject:[NSString stringWithFormat:@"  @prop %@", name]];
                break;
            }
        }
    }
    if (props) free(props);

    unsigned int mCount = 0;
    Method *methods = class_copyMethodList(cls, &mCount);
    NSUInteger mShown = 0;
    for (unsigned int i = 0; i < mCount && mShown < 60; i++) {
        NSString *name = NSStringFromSelector(method_getName(methods[i]));
        NSString *low = name.lowercaseString;
        for (NSString *kw in kws) {
            if ([low containsString:kw]) {
                [lines addObject:[NSString stringWithFormat:@"  - %@", name]];
                mShown++;
                break;
            }
        }
    }
    if (methods) free(methods);
    return [lines componentsJoinedByString:@"\n"];
}

static NSArray<UIView *> *DLG_ScanBottomBarCandidates(UIWindow *window) {
    NSMutableArray<UIView *> *candidates = [NSMutableArray array];
    if (!window) return candidates;

    CGFloat screenW = window.bounds.size.width;
    CGFloat screenH = window.bounds.size.height;
    NSMutableArray<UIView *> *queue = [NSMutableArray arrayWithObject:window];
    NSUInteger visited = 0;

    while (queue.count > 0 && visited < 1500 && candidates.count < 25) {
        UIView *v = queue.firstObject;
        [queue removeObjectAtIndex:0];
        visited++;

        if (v.hidden || v.alpha <= 0.01 || v.tag == DLGNativeTabBarTag) continue;
        CGRect f = [v convertRect:v.bounds toView:window];
        NSString *clsName = NSStringFromClass([v class]);
        NSString *low = clsName.lowercaseString;
        BOOL isTabBar = [v isKindOfClass:[UITabBar class]];
        BOOL bottomWide = (f.size.width >= screenW * 0.7 &&
                           f.size.height >= 36.0 &&
                           f.size.height <= 140.0 &&
                           CGRectGetMaxY(f) >= screenH - 160.0);
        BOOL nameHit = ([low containsString:@"tab"] || [low containsString:@"bar"] ||
                        [low containsString:@"bottom"] || [low containsString:@"nav"]);

        if (isTabBar || (bottomWide && (nameHit || v.subviews.count >= 3))) {
            [candidates addObject:v];
        }
        [queue addObjectsFromArray:v.subviews];
    }
    return candidates;
}

static UIView *DLG_PickBestCandidate(NSArray<UIView *> *candidates) {
    UIView *best = nil;
    NSInteger bestScore = -1;
    for (UIView *v in candidates) {
        NSString *low = NSStringFromClass([v class]).lowercaseString;
        NSInteger score = 0;
        if ([v isKindOfClass:[UITabBar class]]) score += 50;
        if ([low containsString:@"tabbar"]) score += 40;
        if ([low containsString:@"bottom"]) score += 20;
        if ([low containsString:@"tab"]) score += 15;
        if ([low containsString:@"bar"]) score += 10;
        if (v.subviews.count >= 3) score += 10;
        if (score > bestScore) {
            bestScore = score;
            best = v;
        }
    }
    return best ?: candidates.firstObject;
}

static NSString *DLG_BuildOneShotReport(UIWindow *window, UIView * _Nullable targetView) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    [lines addObject:DLG_DescribeSystemAndPlist(window)];

    NSArray<UIView *> *candidates = DLG_ScanBottomBarCandidates(window);
    if (!targetView) {
        [lines addObject:@"\n=== 底部栏候选列表 ==="];
        if (candidates.count == 0) {
            [lines addObject:@"未自动检测到明显的底部栏候选视图，请打开 FLEX 手动点击底部栏查看类名。"];
            return [lines componentsJoinedByString:@"\n"];
        }
        for (NSUInteger i = 0; i < candidates.count; i++) {
            UIView *v = candidates[i];
            CGRect f = [v convertRect:v.bounds toView:window];
            UIViewController *vc = DLG_OwningVC(v);
            [lines addObject:[NSString stringWithFormat:@"#%lu %@ (y=%.0f h=%.0f w=%.0f) bg=%@ sub=%lu vc=%@",
                              (unsigned long)(i + 1),
                              NSStringFromClass([v class]),
                              f.origin.y, f.size.height, f.size.width,
                              DLG_DescribeColor(v.backgroundColor),
                              (unsigned long)v.subviews.count,
                              vc ? NSStringFromClass([vc class]) : @"nil"]];
        }
        targetView = DLG_PickBestCandidate(candidates);
    }

    if (targetView) {
        [lines addObject:@""];
        // 无论扫描命中哪个候选，都附加 AWENormalModeTabBarController 与 AWENormalModeTabBar 的实时状态（即使 hidden=YES）
        UIView *normalBar = nil;
        NSMutableArray<UIView *> *nbq = [NSMutableArray arrayWithObject:window];
        while (nbq.count > 0) {
            UIView *cur = nbq.firstObject;
            [nbq removeObjectAtIndex:0];
            if ([NSStringFromClass([cur class]) isEqualToString:@"AWENormalModeTabBar"]) {
                normalBar = cur;
                break;
            }
            [nbq addObjectsFromArray:cur.subviews];
        }
        if (normalBar) {
            UIViewController *owner = DLG_OwningVC(normalBar);
            if ([owner isKindOfClass:[UITabBarController class]]) {
                UITabBarController *tbc = (UITabBarController *)owner;
                UIViewController *selVC = tbc.selectedViewController;
                UIViewController *contentVC = selVC;
                if ([selVC isKindOfClass:[UINavigationController class]]) {
                    contentVC = ((UINavigationController *)selVC).topViewController ?: selVC;
                }
                [lines addObject:[NSString stringWithFormat:@"=== TBC 状态 ===\nselectedIndex=%lu viewControllers=%lu selectedVC=%@ topVC=%@ navCount=%lu",
                                  (unsigned long)tbc.selectedIndex,
                                  (unsigned long)tbc.viewControllers.count,
                                  selVC ? NSStringFromClass([selVC class]) : @"nil",
                                  contentVC ? NSStringFromClass([contentVC class]) : @"nil",
                                  (unsigned long)([selVC isKindOfClass:[UINavigationController class]] ? ((UINavigationController *)selVC).viewControllers.count : 0)]];
                if (contentVC.view) {
                    CGFloat sw = window.bounds.size.width;
                    CGFloat sh = window.bounds.size.height;
                    NSMutableArray<NSString *> *containers = [NSMutableArray array];
                    NSMutableArray<UIView *> *cq = [NSMutableArray arrayWithObject:contentVC.view];
                    NSUInteger cVisited = 0;
                    while (cq.count > 0 && cVisited < 400 && containers.count < 16) {
                        UIView *cv = cq.firstObject;
                        [cq removeObjectAtIndex:0];
                        cVisited++;
                        if (cv.hidden || cv.alpha <= 0.05) continue;
                        CGRect cf = [cv convertRect:cv.bounds toView:window];
                        if (cf.size.width >= sw * 0.9 && cf.size.height >= 400.0) {
                            UIViewController *cvc = DLG_OwningVC(cv);
                            [containers addObject:[NSString stringWithFormat:@"  %@ (y=%.0f h=%.0f end=%.0f/%.0f) bg=%@ sab=%.0f vc=%@",
                                                   NSStringFromClass([cv class]),
                                                   cf.origin.y, cf.size.height, cf.origin.y + cf.size.height, sh,
                                                   DLG_DescribeColor(cv.backgroundColor),
                                                   cv.safeAreaInsets.bottom,
                                                   cvc ? NSStringFromClass([cvc class]) : @"nil"]];
                        }
                        [cq addObjectsFromArray:cv.subviews];
                    }
                    if (containers.count > 0) {
                        [lines addObject:@"=== 内容区全宽容器 ==="];
                        [lines addObjectsFromArray:containers];
                    }
                }
            }
            @try {
                id prog = [normalBar valueForKey:@"awe_lightModeProgress"];
                id del = [normalBar valueForKey:@"tabBarDelegate"];
                id btns = [normalBar valueForKey:@"tabBarButtons"];
                [lines addObject:[NSString stringWithFormat:@"normalBar hidden=%d alpha=%.2f lightModeProgress=%@ tabBarDelegate=%@ tabBarButtons=%lu",
                                  normalBar.hidden ? 1 : 0, normalBar.alpha,
                                  prog ?: @"nil",
                                  del ? NSStringFromClass([del class]) : @"nil",
                                  [btns isKindOfClass:[NSArray class]] ? (unsigned long)[btns count] : 0]];
            } @catch (NSException * __unused ex) {
            }

            // 检查 UILayoutContainerView -> _UITabBarContainerWrapperView -> _UITabBarContainerView -> AWEFakeTabBar
            if (normalBar.superview) {
                for (UIView *sib in normalBar.superview.subviews) {
                    NSString *sibCls = NSStringFromClass([sib class]);
                    if ([sibCls containsString:@"_UITabBarContainerWrapperView"]) {
                        for (UIView *c in sib.subviews) {
                            if ([NSStringFromClass([c class]) containsString:@"_UITabBarContainerView"]) {
                                for (UIView *grand in c.subviews) {
                                    if ([NSStringFromClass([grand class]) isEqualToString:@"AWEFakeTabBar"]) {
                                        [lines addObject:@"\n=== AWEFakeTabBar 视图树 ==="];
                                        DLG_AppendViewTree(grand, window, 0, 3, 40, lines);
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // 列出所有可见的底部全宽叠层（含 layer.backgroundColor 与 CAGradientLayer，快速定位首页/朋友下残留的背景条）
        CGFloat sw = window.bounds.size.width;
        CGFloat sh = window.bounds.size.height;
        NSMutableArray<NSString *> *overlays = [NSMutableArray array];
        NSMutableArray<UIView *> *oq = [NSMutableArray arrayWithObject:window];
        NSUInteger visited = 0;
        while (oq.count > 0 && visited < 2200 && overlays.count < 28) {
            UIView *v = oq.firstObject;
            [oq removeObjectAtIndex:0];
            visited++;
            if (v.hidden || v.alpha <= 0.05 || v.tag == DLGNativeTabBarTag) continue;
            if (v != window) {
                CGRect f = [v convertRect:v.bounds toView:window];
                BOOL wide = (f.size.width >= sw * 0.85);
                BOOL thinLine = (f.origin.y >= sh - 110.0 && f.origin.y <= sh - 55.0 &&
                                 f.size.height >= 0.3 && f.size.height <= 6.0);
                BOOL bottomBand = (f.origin.y >= sh - 160.0 && f.origin.y < sh - 5.0 &&
                                   f.size.height >= 16.0 && f.size.height <= 180.0);
                if (wide && (thinLine || bottomBand)) {
                    NSString *bg = DLG_DescribeColor(v.backgroundColor);
                    NSString *lbg = v.layer.backgroundColor
                        ? DLG_DescribeColor([UIColor colorWithCGColor:v.layer.backgroundColor])
                        : @"nil";
                    BOOL hasGrad = [v.layer isKindOfClass:[CAGradientLayer class]];
                    if (!hasGrad) {
                        for (CALayer *sl in v.layer.sublayers) {
                            if ([sl isKindOfClass:[CAGradientLayer class]] && !sl.hidden && sl.opacity > 0.05f) {
                                hasGrad = YES;
                                break;
                            }
                        }
                    }
                    NSString *extra = [v isKindOfClass:[UIVisualEffectView class]] ? @" [Blur]" :
                                      ([v isKindOfClass:[UIImageView class]] && ((UIImageView *)v).image ? @" [Img]" : @"");
                    NSString *gradTag = hasGrad ? @" [Grad]" : @"";
                    NSString *layerTag = [lbg isEqualToString:@"nil"] ? @"" : [NSString stringWithFormat:@" lbg=%@", lbg];
                    [overlays addObject:[NSString stringWithFormat:@"  %@%@%@ (y=%.0f h=%.0f) bg=%@%@ opq=%d a=%.2f sup=%@",
                                         NSStringFromClass([v class]), extra, gradTag, f.origin.y, f.size.height, bg, layerTag,
                                         v.opaque ? 1 : 0, v.alpha,
                                         v.superview ? NSStringFromClass([v.superview class]) : @"nil"]];
                }
            }
            [oq addObjectsFromArray:v.subviews];
        }
        if (overlays.count > 0) {
            [lines addObject:@"\n=== 可见底部全宽叠层 ==="];
            [lines addObjectsFromArray:overlays];
        }

        [lines addObject:@""];
        DLG_AppendAncestorsAndSiblings(targetView, window, lines);
        [lines addObject:@"=== 目标视图树 ==="];
        DLG_AppendViewTree(targetView, window, 0, 5, 220, lines);
        [lines addObject:@""];
        [lines addObject:DLG_DumpFilteredClassInfo([targetView class])];
    }

    return [lines componentsJoinedByString:@"\n"];
}

static NSString *DLG_CompactButtonTitles(UIView *normalBar) {
    if (!normalBar) return @"";
    NSMutableArray<NSString *> *titles = [NSMutableArray array];
    @try {
        id btns = [normalBar valueForKey:@"tabBarButtons"];
        if ([btns isKindOfClass:[NSArray class]]) {
            for (UIView *b in (NSArray *)btns) {
                if (![b isKindOfClass:[UIView class]]) continue;
                NSString *found = nil;
                NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:b];
                while (q.count > 0 && !found) {
                    UIView *cur = q.firstObject;
                    [q removeObjectAtIndex:0];
                    if (cur != b && (cur.hidden || cur.alpha <= 0.05)) continue;
                    if ([cur isKindOfClass:[UILabel class]]) {
                        NSString *t = ((UILabel *)cur).text;
                        if (t.length > 0) { found = t; break; }
                    }
                    [q addObjectsFromArray:cur.subviews];
                }
                [titles addObject:(found ?: (NSStringFromClass([b class]).length > 0 && [NSStringFromClass([b class]) containsString:@"Plus"] ? @"+" : @"?"))];
            }
        }
    } @catch (NSException * __unused ex) {
    }
    return titles.count > 0 ? [titles componentsJoinedByString:@","] : @"";
}

static NSString *DLG_BuildCompactPageSnapshot(UIWindow *window, NSUInteger indexNumber) {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    CGFloat sw = window.bounds.size.width;
    CGFloat sh = window.bounds.size.height;

    UIView *normalBar = nil;
    UIView *nativeBar = nil;
    NSMutableArray<UIView *> *nbq = [NSMutableArray arrayWithObject:window];
    while (nbq.count > 0) {
        UIView *cur = nbq.firstObject;
        [nbq removeObjectAtIndex:0];
        if (!normalBar && [NSStringFromClass([cur class]) isEqualToString:@"AWENormalModeTabBar"]) {
            normalBar = cur;
        }
        if (!nativeBar && cur.tag == DLGNativeTabBarTag) {
            nativeBar = cur;
        }
        if (normalBar && nativeBar) break;
        [nbq addObjectsFromArray:cur.subviews];
    }

    NSInteger tabIdx = -1;
    NSString *topVCName = @"nil";
    UIViewController *contentVC = nil;
    if (normalBar) {
        UIViewController *owner = DLG_OwningVC(normalBar);
        if ([owner isKindOfClass:[UITabBarController class]]) {
            UITabBarController *tbc = (UITabBarController *)owner;
            tabIdx = (NSInteger)tbc.selectedIndex;
            UIViewController *selVC = tbc.selectedViewController;
            contentVC = selVC;
            if ([selVC isKindOfClass:[UINavigationController class]]) {
                contentVC = ((UINavigationController *)selVC).topViewController ?: selVC;
            }
            topVCName = contentVC ? NSStringFromClass([contentVC class]) : @"nil";
        }
    }

    [lines addObject:[NSString stringWithFormat:@"=== [页#%lu] tab=%ld topVC=%@ ===",
                      (unsigned long)indexNumber, (long)tabIdx, topVCName]];

    if (normalBar) {
        NSString *btnTitles = DLG_CompactButtonTitles(normalBar);
        id prog = nil;
        NSString *btn0Gest = @"";
        @try {
            prog = [normalBar valueForKey:@"awe_lightModeProgress"];
            id btns = [normalBar valueForKey:@"tabBarButtons"];
            if ([btns isKindOfClass:[NSArray class]] && [(NSArray *)btns count] > 0) {
                UIView *b0 = [(NSArray *)btns firstObject];
                if ([b0 isKindOfClass:[UIView class]]) {
                    btn0Gest = DLG_DescribeGestureTargets(b0);
                }
            }
        } @catch (NSException * __unused ex) {}
        [lines addObject:[NSString stringWithFormat:@"hostBar hid=%d a=%.2f light=%@ btns=[%@]%@",
                          normalBar.hidden ? 1 : 0, normalBar.alpha, prog ?: @"?", btnTitles, btn0Gest]];
    }
    if (nativeBar) {
        CGRect nf = [nativeBar convertRect:nativeBar.bounds toView:window];
        [lines addObject:[NSString stringWithFormat:@"nativeBar hid=%d a=%.2f y=%.0f h=%.0f",
                          nativeBar.hidden ? 1 : 0, nativeBar.alpha, nf.origin.y, nf.size.height]];
    } else {
        [lines addObject:@"nativeBar=nil"];
    }

    // 1. 仅记录未铺满底部或带非透明背景的内容容器
    if (contentVC.view) {
        NSMutableArray<NSString *> *containers = [NSMutableArray array];
        NSMutableArray<UIView *> *cq = [NSMutableArray arrayWithObject:contentVC.view];
        NSUInteger cVisited = 0;
        while (cq.count > 0 && cVisited < 400 && containers.count < 10) {
            UIView *cv = cq.firstObject;
            [cq removeObjectAtIndex:0];
            cVisited++;
            if (cv.hidden || cv.alpha <= 0.05) continue;
            CGRect cf = [cv convertRect:cv.bounds toView:window];
            if (cf.size.width >= sw * 0.9 && cf.size.height >= 400.0) {
                NSString *bg = DLG_DescribeColor(cv.backgroundColor);
                CGFloat endY = cf.origin.y + cf.size.height;
                BOOL notFull = (endY < sh - 2.0);
                BOOL hasBg = (![bg isEqualToString:@"nil"] && ![bg isEqualToString:@"clear"]);
                if (notFull || hasBg) {
                    UIViewController *cvc = DLG_OwningVC(cv);
                    [containers addObject:[NSString stringWithFormat:@"  %@ (y=%.0f h=%.0f end=%.0f) bg=%@ sab=%.0f vc=%@",
                                           NSStringFromClass([cv class]), cf.origin.y, cf.size.height, endY,
                                           bg, cv.safeAreaInsets.bottom,
                                           cvc ? NSStringFromClass([cvc class]) : @"nil"]];
                }
            }
            [cq addObjectsFromArray:cv.subviews];
        }
        if (containers.count > 0) {
            [lines addObject:@"容器(未铺底/有底色):"];
            [lines addObjectsFromArray:containers];
        }
    }

    // 2. 仅记录可见的底部全宽叠层与细线（自动忽略无色 _UITabBarContainerWrapperView）
    NSMutableArray<NSString *> *overlays = [NSMutableArray array];
    NSMutableArray<UIView *> *oq = [NSMutableArray arrayWithObject:window];
    NSUInteger visited = 0;
    while (oq.count > 0 && visited < 2000 && overlays.count < 14) {
        UIView *v = oq.firstObject;
        [oq removeObjectAtIndex:0];
        visited++;
        if (v.hidden || v.alpha <= 0.05 || v.tag == DLGNativeTabBarTag) continue;
        if (v != window) {
            CGRect f = [v convertRect:v.bounds toView:window];
            BOOL wide = (f.size.width >= sw * 0.85);
            BOOL thinLine = (f.origin.y >= sh - 110.0 && f.origin.y <= sh - 55.0 &&
                             f.size.height >= 0.3 && f.size.height <= 6.0);
            BOOL bottomBand = (f.origin.y >= sh - 160.0 && f.origin.y < sh - 5.0 &&
                               f.size.height >= 16.0 && f.size.height <= 180.0);
            if (wide && (thinLine || bottomBand)) {
                NSString *cls = NSStringFromClass([v class]);
                NSString *bg = DLG_DescribeColor(v.backgroundColor);
                if ([cls containsString:@"_UITabBarContainerWrapperView"] && [bg isEqualToString:@"nil"]) {
                    [oq addObjectsFromArray:v.subviews];
                    continue;
                }
                NSString *lbg = v.layer.backgroundColor
                    ? DLG_DescribeColor([UIColor colorWithCGColor:v.layer.backgroundColor])
                    : @"nil";
                NSString *extra = [v isKindOfClass:[UIVisualEffectView class]] ? @"[Blur]" :
                                  ([v isKindOfClass:[UIImageView class]] && ((UIImageView *)v).image ? @"[Img]" : @"");
                NSString *layerTag = [lbg isEqualToString:@"nil"] ? @"" : [NSString stringWithFormat:@" lbg=%@", lbg];
                UIViewController *ovc = DLG_OwningVC(v);
                [overlays addObject:[NSString stringWithFormat:@"  %@%@ (y=%.0f h=%.0f) bg=%@%@ sup=%@ vc=%@",
                                     cls, extra, f.origin.y, f.size.height, bg, layerTag,
                                     v.superview ? NSStringFromClass([v.superview class]) : @"nil",
                                     ovc ? NSStringFromClass([ovc class]) : @"nil"]];
            }
        }
        [oq addObjectsFromArray:v.subviews];
    }
    if (overlays.count > 0) {
        [lines addObject:@"底部叠层/细线:"];
        [lines addObjectsFromArray:overlays];
    }

    Class livePreCls = NSClassFromString(@"AWELiveNewPreStreamViewController");
    if (livePreCls && contentVC.view) {
        UIView *liveRoot = nil;
        NSMutableArray<UIView *> *lq = [NSMutableArray arrayWithObject:contentVC.view];
        NSUInteger lVis = 0;
        while (lq.count > 0 && lVis < 400) {
            UIView *lv = lq.firstObject;
            [lq removeObjectAtIndex:0];
            lVis++;
            if (lv.hidden || lv.alpha <= 0.05) continue;
            UIViewController *lvc = DLG_OwningVC(lv);
            if (lvc && [lvc isKindOfClass:livePreCls] && lv == lvc.view) {
                CGRect lr = [lv convertRect:lv.bounds toView:window];
                if (lr.origin.y >= -20.0 && lr.origin.y < sh - 100.0 && lr.size.height >= 600.0) {
                    liveRoot = lv;
                    break;
                }
            }
            [lq addObjectsFromArray:lv.subviews];
        }
        if (liveRoot) {
            NSMutableArray<NSString *> *liveItems = [NSMutableArray array];
            NSMutableArray<UIView *> *iq = [NSMutableArray arrayWithObject:liveRoot];
            NSUInteger iVis = 0;
            while (iq.count > 0 && iVis < 600 && liveItems.count < 10) {
                UIView *iv = iq.firstObject;
                [iq removeObjectAtIndex:0];
                iVis++;
                if (iv.hidden || iv.alpha <= 0.05) continue;
                if (iv != liveRoot) {
                    CGRect ir = [iv convertRect:iv.bounds toView:window];
                    if (ir.origin.y >= sh * 0.45 && ir.size.height >= 16.0 && ir.size.height <= 200.0 && ir.size.width >= 60.0) {
                        NSString *lblTxt = nil;
                        if ([iv isKindOfClass:[UILabel class]]) lblTxt = ((UILabel *)iv).text;
                        else if ([iv isKindOfClass:[UIButton class]]) lblTxt = ((UIButton *)iv).currentTitle;
                        NSString *tTag = lblTxt.length > 0 ? [NSString stringWithFormat:@" \"%@\"", lblTxt] : @"";
                        [liveItems addObject:[NSString stringWithFormat:@"  %@ (x=%.0f y=%.0f w=%.0f h=%.0f)%@",
                                              NSStringFromClass([iv class]),
                                              ir.origin.x, ir.origin.y, ir.size.width, ir.size.height, tTag]];
                    }
                }
                [iq addObjectsFromArray:iv.subviews];
            }
            if (liveItems.count > 0) {
                [lines addObject:@"直播控件:"];
                [lines addObjectsFromArray:liveItems];
            }
        }
    }

    return [lines componentsJoinedByString:@"\n"];
}

static NSString * const DLGConfigHideFloatBtnKey = @"com.dlg.hideFloatBtn";
static const NSInteger kDLGFloatingBtnTag = 2026032;

@interface DLGScoutHandler : NSObject
@property (nonatomic, strong) NSMutableArray<NSString *> *snapshots;
@property (nonatomic, weak) UIButton *floatingBtn;
+ (instancetype)shared;
- (void)handleThreeFingerLongPress:(UILongPressGestureRecognizer *)gesture;
- (void)openDebugMenu;
- (void)ensureFloatingButtonInWindow:(UIWindow *)window;
@end

@implementation DLGScoutHandler

+ (instancetype)shared {
    static DLGScoutHandler *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[DLGScoutHandler alloc] init];
        instance.snapshots = [NSMutableArray array];
    });
    return instance;
}

- (void)showQuickToast:(NSString *)text inWindow:(UIWindow *)window {
    if (!window) return;
    CGFloat topY = MAX(window.safeAreaInsets.top + 8.0, 56.0);
    CGFloat width = MIN(window.bounds.size.width - 40.0, 320.0);
    UILabel *toast = [[UILabel alloc] initWithFrame:CGRectMake((window.bounds.size.width - width) * 0.5, topY, width, 34.0)];
    toast.text = text;
    toast.textColor = [UIColor whiteColor];
    toast.backgroundColor = [[UIColor systemBlueColor] colorWithAlphaComponent:0.90];
    toast.font = [UIFont boldSystemFontOfSize:12.5];
    toast.textAlignment = NSTextAlignmentCenter;
    toast.layer.cornerRadius = 17.0;
    toast.clipsToBounds = YES;
    toast.alpha = 0.0;
    [window addSubview:toast];
    [UIView animateWithDuration:0.2 animations:^{
        toast.alpha = 1.0;
    } completion:^(BOOL __unused finished) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.25 animations:^{
                toast.alpha = 0.0;
            } completion:^(BOOL __unused done) {
                [toast removeFromSuperview];
            }];
        });
    }];
}

- (void)quickCaptureInWindow:(UIWindow *)window {
    if (!window) return;
    NSString *snap = DLG_BuildCompactPageSnapshot(window, self.snapshots.count + 1);
    [self.snapshots addObject:snap];
    NSString *combined = [self.snapshots componentsJoinedByString:@"\n\n"];
    [UIPasteboard generalPasteboard].string = combined;
    [self showQuickToast:[NSString stringWithFormat:@"已采集第 %lu 页并复制全部快照", (unsigned long)self.snapshots.count]
                inWindow:window];
}

- (void)handleFloatingTap:(UIButton *)sender {
    (void)sender;
    [self openDebugMenu];
}

- (void)handleFloatingLongPress:(UILongPressGestureRecognizer *)gr {
    if (gr.state != UIGestureRecognizerStateBegan) return;
    UIWindow *window = gr.view.window ?: DLG_FindActiveKeyWindow();
    UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [fb impactOccurred];
    [self quickCaptureInWindow:window];
}

- (void)handleFloatingPan:(UIPanGestureRecognizer *)pan {
    UIView *btn = pan.view;
    UIView *sup = btn.superview;
    if (!btn || !sup) return;
    CGPoint trans = [pan translationInView:sup];
    CGPoint center = CGPointMake(btn.center.x + trans.x, btn.center.y + trans.y);
    CGFloat halfW = btn.bounds.size.width * 0.5;
    CGFloat halfH = btn.bounds.size.height * 0.5;
    CGFloat topMin = MAX(sup.safeAreaInsets.top + halfH + 8.0, 70.0);
    CGFloat botMax = sup.bounds.size.height - MAX(sup.safeAreaInsets.bottom, 34.0) - halfH - 70.0;
    center.x = MAX(halfW + 8.0, MIN(sup.bounds.size.width - halfW - 8.0, center.x));
    center.y = MAX(topMin, MIN(botMax, center.y));
    btn.center = center;
    [pan setTranslation:CGPointZero inView:sup];

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        CGFloat snapX = (center.x < sup.bounds.size.width * 0.5)
            ? (halfW + 10.0)
            : (sup.bounds.size.width - halfW - 10.0);
        [UIView animateWithDuration:0.22 animations:^{
            btn.center = CGPointMake(snapX, center.y);
        }];
    }
}

- (void)ensureFloatingButtonInWindow:(UIWindow *)window {
    if (!window) return;
    BOOL hiddenPref = [[NSUserDefaults standardUserDefaults] boolForKey:DLGConfigHideFloatBtnKey];
    UIButton *btn = (UIButton *)[window viewWithTag:kDLGFloatingBtnTag];
    if (hiddenPref) {
        btn.hidden = YES;
        return;
    }
    if (!btn) {
        CGFloat sw = window.bounds.size.width;
        btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.tag = kDLGFloatingBtnTag;
        btn.frame = CGRectMake(sw - 52.0, 220.0, 42.0, 42.0);
        btn.backgroundColor = [[UIColor blackColor] colorWithAlphaComponent:0.55];
        btn.layer.cornerRadius = 21.0;
        btn.layer.borderWidth = 1.0;
        btn.layer.borderColor = [[UIColor whiteColor] colorWithAlphaComponent:0.35].CGColor;
        btn.clipsToBounds = YES;
        [btn setTitle:@"LG" forState:UIControlStateNormal];
        [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont boldSystemFontOfSize:13.0];
        [btn addTarget:self action:@selector(handleFloatingTap:) forControlEvents:UIControlEventTouchUpInside];

        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleFloatingPan:)];
        [btn addGestureRecognizer:pan];

        UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleFloatingLongPress:)];
        lp.minimumPressDuration = 0.45;
        [btn addGestureRecognizer:lp];

        [window addSubview:btn];
    }
    btn.hidden = NO;
    [window bringSubviewToFront:btn];
    self.floatingBtn = btn;
}

- (void)presentReport:(NSString *)report title:(NSString *)title onVC:(UIViewController *)topVC {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:report
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"复制报告"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        [UIPasteboard generalPasteboard].string = report;
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"关闭"
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [topVC presentViewController:alert animated:YES completion:nil];
}

- (void)handleThreeFingerLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    [self openDebugMenu];
}

- (void)openDebugMenu {
    UIWindow *window = DLG_FindActiveKeyWindow();
    if (!window || !window.rootViewController) return;
    UIViewController *topVC = DLG_TopViewController(window.rootViewController);

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    BOOL enabled = [([defaults objectForKey:DLGConfigEnabledKey] ?: @YES) boolValue];
    NSInteger themeMode = [([defaults objectForKey:DLGConfigThemeModeKey] ?: @0) integerValue];
    NSString *themeLabel = (themeMode == 1) ? @"强制深色" : ((themeMode == 2) ? @"强制浅色" : @"自动跟随宿主");

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"DouyinLG 调试面板"
                                                                   message:[NSString stringWithFormat:@"液态玻璃底栏: %@ | 明暗: %@ | 已存快照: %lu 页",
                                                                            enabled ? @"开启" : @"关闭",
                                                                            themeLabel,
                                                                            (unsigned long)self.snapshots.count]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];

    [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"📸 采集当前页精简快照 (已存 %lu 页)", (unsigned long)self.snapshots.count]
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        NSString *snap = DLG_BuildCompactPageSnapshot(window, self.snapshots.count + 1);
        [self.snapshots addObject:snap];
        NSString *combined = [self.snapshots componentsJoinedByString:@"\n\n"];
        [UIPasteboard generalPasteboard].string = combined;
        [self showQuickToast:[NSString stringWithFormat:@"已采集第 %lu 页并复制全部快照", (unsigned long)self.snapshots.count]
                    inWindow:window];
    }]];

    if (self.snapshots.count > 0) {
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"📋 查看 / 清空多页快照 (%lu 页)", (unsigned long)self.snapshots.count]
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction * _Nonnull a) {
            (void)a;
            NSString *combined = [self.snapshots componentsJoinedByString:@"\n\n"];
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"多页精简快照"
                                                                           message:combined
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"复制全部"
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction * _Nonnull act) {
                (void)act;
                [UIPasteboard generalPasteboard].string = combined;
            }]];
            [alert addAction:[UIAlertAction actionWithTitle:@"清空重采"
                                                      style:UIAlertActionStyleDestructive
                                                    handler:^(UIAlertAction * _Nonnull act) {
                (void)act;
                [self.snapshots removeAllObjects];
            }]];
            [alert addAction:[UIAlertAction actionWithTitle:@"关闭"
                                                      style:UIAlertActionStyleCancel
                                                    handler:nil]];
            [topVC presentViewController:alert animated:YES completion:nil];
        }]];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:(enabled ? @"关闭液态玻璃底栏 (恢复原版)" : @"开启液态玻璃底栏")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        [defaults setBool:!enabled forKey:DLGConfigEnabledKey];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"切换明暗模式 (自动 / 深色 / 浅色)"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        NSInteger next = (themeMode + 1) % 3;
        [defaults setInteger:next forKey:DLGConfigThemeModeKey];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"生成单页完整报告 (含视图树)"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        NSString *report = DLG_BuildOneShotReport(window, nil);
        [self presentReport:report title:@"抖音底栏完整侦察报告" onVC:topVC];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"选择候选底栏深入导出…"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        NSArray<UIView *> *candidates = DLG_ScanBottomBarCandidates(window);
        UIAlertController *picker = [UIAlertController alertControllerWithTitle:@"选择候选底栏"
                                                                        message:@"选择后将导出其父级/同级、视图树和类结构"
                                                                 preferredStyle:UIAlertControllerStyleActionSheet];
        NSUInteger maxItems = MIN(candidates.count, (NSUInteger)10);
        for (NSUInteger i = 0; i < maxItems; i++) {
            UIView *v = candidates[i];
            CGRect f = [v convertRect:v.bounds toView:window];
            NSString *label = [NSString stringWithFormat:@"%@ (y=%.0f h=%.0f)",
                               NSStringFromClass([v class]), f.origin.y, f.size.height];
            [picker addAction:[UIAlertAction actionWithTitle:label
                                                       style:UIAlertActionStyleDefault
                                                     handler:^(UIAlertAction * _Nonnull act) {
                (void)act;
                NSString *report = DLG_BuildOneShotReport(window, v);
                [self presentReport:report title:label onVC:topVC];
            }]];
        }
        [picker addAction:[UIAlertAction actionWithTitle:@"手动输入类名…"
                                                   style:UIAlertActionStyleDefault
                                                 handler:^(UIAlertAction * _Nonnull act) {
            (void)act;
            UIAlertController *input = [UIAlertController alertControllerWithTitle:@"输入目标类名"
                                                                           message:@"例如：AWETabBar"
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [input addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull tf) {
                tf.placeholder = @"ClassName";
                tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
                tf.autocorrectionType = UITextAutocorrectionTypeNo;
            }];
            [input addAction:[UIAlertAction actionWithTitle:@"导出"
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(UIAlertAction * _Nonnull okAct) {
                (void)okAct;
                NSString *clsName = input.textFields.firstObject.text ?: @"";
                Class cls = NSClassFromString(clsName);
                if (!cls) {
                    [self presentReport:[NSString stringWithFormat:@"未找到类：%@", clsName]
                                  title:@"导出失败"
                                   onVC:topVC];
                    return;
                }
                UIView *found = nil;
                NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:window];
                while (q.count > 0) {
                    UIView *cur = q.firstObject;
                    [q removeObjectAtIndex:0];
                    if ([cur isKindOfClass:cls]) { found = cur; break; }
                    [q addObjectsFromArray:cur.subviews];
                }
                NSString *report = found ? DLG_BuildOneShotReport(window, found)
                                         : DLG_DumpFilteredClassInfo(cls);
                [self presentReport:report title:clsName onVC:topVC];
            }]];
            [input addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            [topVC presentViewController:input animated:YES completion:nil];
        }]];
        [picker addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        if (picker.popoverPresentationController) {
            picker.popoverPresentationController.sourceView = window;
            picker.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(window.bounds),
                                                                         CGRectGetMidY(window.bounds), 1, 1);
        }
        [topVC presentViewController:picker animated:YES completion:nil];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"检查 Info.plist 与 UIGlassEffect"
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        [self presentReport:DLG_DescribeSystemAndPlist(window) title:@"系统与 Info.plist" onVC:topVC];
    }]];

    BOOL flexLoaded = (NSClassFromString(@"FLEXManager") != nil);
    [sheet addAction:[UIAlertAction actionWithTitle:(flexLoaded ? @"打开 FLEX 调试器" : @"打开 FLEX (需先注入 FLEX.dylib)")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        Class flexCls = NSClassFromString(@"FLEXManager");
        SEL sharedSel = @selector(sharedManager);
        SEL showSel = @selector(showExplorer);
        if (flexCls && [flexCls respondsToSelector:sharedSel]) {
            id mgr = ((id (*)(id, SEL))objc_msgSend)(flexCls, sharedSel);
            if (mgr && [mgr respondsToSelector:showSel]) {
                ((void (*)(id, SEL))objc_msgSend)(mgr, showSel);
                return;
            }
        }
        [self presentReport:@"未检测到 FLEX.dylib。\n可在 GitHub Actions 运行 Build FLEX dylib workflow 获取后与本 dylib 一起注入。"
                      title:@"提示"
                       onVC:topVC];
    }]];

    for (NSArray *it in @[@[@"Feed扩展", @"dlg.debug.feed"], @[@"底栏显隐拦截", @"dlg.debug.sethidden"], @[@"其他Layout", @"dlg.debug.layout"], @[@"底栏同步", @"dlg.debug.sync"], @[@"液态玻璃栏", @"dlg.debug.native"], @[@"FeedFrame", @"dlg.debug.feedframe"], @[@"Plus覆盖层", @"dlg.debug.plus"]]) {
        id v = [defaults objectForKey:it[1]];
        BOOL on = v ? [v boolValue] : YES;
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"调试-%@：%@", it[0], on ? @"开" : @"关"] style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
            [defaults setBool:!on forKey:it[1]];
        }]];
    }
    BOOL hideFloat = [defaults boolForKey:DLGConfigHideFloatBtnKey];
    [sheet addAction:[UIAlertAction actionWithTitle:(hideFloat ? @"显示悬浮调试按钮 (LG)" : @"隐藏悬浮调试按钮 (LG)")
                                              style:UIAlertActionStyleDefault
                                            handler:^(UIAlertAction * _Nonnull a) {
        (void)a;
        [defaults setBool:!hideFloat forKey:DLGConfigHideFloatBtnKey];
        [self ensureFloatingButtonInWindow:window];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];

    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = window;
        sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(window.bounds),
                                                                    CGRectGetMidY(window.bounds), 1, 1);
    }
    [topVC presentViewController:sheet animated:YES completion:nil];
}

@end

static void DLG_ShowStartupBadge(UIWindow *window) {
    CGFloat topY = MAX(window.safeAreaInsets.top + 8.0, 56.0);
    CGFloat width = MIN(window.bounds.size.width - 40.0, 310.0);
    UILabel *badge = [[UILabel alloc] initWithFrame:CGRectMake((window.bounds.size.width - width) * 0.5, topY, width, 34.0)];
    BOOL glassOK = DLG_IsNativeLiquidGlassAvailable();
    badge.text = glassOK ? @"DouyinLG 已加载 · 点 LG 浮标或三指长按"
                         : @"DouyinLG 已加载 · 无 UIGlassEffect";
    badge.textColor = [UIColor whiteColor];
    badge.backgroundColor = [glassOK ? [UIColor systemGreenColor] : [UIColor systemOrangeColor] colorWithAlphaComponent:0.88];
    badge.font = [UIFont boldSystemFontOfSize:12.5];
    badge.textAlignment = NSTextAlignmentCenter;
    badge.layer.cornerRadius = 17.0;
    badge.clipsToBounds = YES;
    badge.alpha = 0.0;
    [window addSubview:badge];

    [UIView animateWithDuration:0.25 animations:^{
        badge.alpha = 1.0;
    } completion:^(BOOL finished) {
        (void)finished;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.8 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [UIView animateWithDuration:0.3 animations:^{
                badge.alpha = 0.0;
            } completion:^(BOOL done) {
                (void)done;
                [badge removeFromSuperview];
            }];
        });
    }];
}

void DLG_InstallScoutOverlay(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        UIWindow *window = DLG_FindActiveKeyWindow();
        if (!window) return;

        if (!objc_getAssociatedObject(window, kDLGGestureInstalledKey)) {
            UILongPressGestureRecognizer *press =
                [[UILongPressGestureRecognizer alloc] initWithTarget:[DLGScoutHandler shared]
                                                              action:@selector(handleThreeFingerLongPress:)];
            press.numberOfTouchesRequired = 3;
            press.minimumPressDuration = 0.8;
            press.cancelsTouchesInView = NO;
            [window addGestureRecognizer:press];
            objc_setAssociatedObject(window, kDLGGestureInstalledKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        [[DLGScoutHandler shared] ensureFloatingButtonInWindow:window];
        DLG_ShowStartupBadge(window);
    });
}

__attribute__((constructor))
static void ViewScannerInit(void) {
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
