#import "DouyinTabBarAdapter.h"
#import "SwizzleHelper.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

NSString * const DLGConfigEnabledKey   = @"com.dlg.enabled";
NSString * const DLGConfigThemeModeKey = @"com.dlg.themeMode";

static const void *kDLGNativeTabBarKey    = &kDLGNativeTabBarKey;
static const void *kDLGNativeDelegateKey  = &kDLGNativeDelegateKey;
static const void *kDLGSavedStateKey      = &kDLGSavedStateKey;
static const void *kDLGLastNormalIdxKey   = &kDLGLastNormalIdxKey;
static const void *kDLGLastObservedVCKey  = &kDLGLastObservedVCKey;
static const void *kDLGInitSyncDoneKey     = &kDLGInitSyncDoneKey;
static const void *kDLGFeedExtendedDeltaKey = &kDLGFeedExtendedDeltaKey;
static const void *kDLGHostWantsHiddenKey  = &kDLGHostWantsHiddenKey;
static const void *kDLGHostWantsAlphaKey   = &kDLGHostWantsAlphaKey;
static const void *kDLGPlusExtractedKey     = &kDLGPlusExtractedKey;
static const void *kDLGPlusLightKey         = &kDLGPlusLightKey;
static const void *kDLGPlusRetryTickKey     = &kDLGPlusRetryTickKey;
static const void *kDLGPlusOverlayKey       = &kDLGPlusOverlayKey;
static const void *kDLGPlusImageViewKey     = &kDLGPlusImageViewKey;
static const void *kDLGPlusMidFadeKey       = &kDLGPlusMidFadeKey;
static const void *kDLGHomeIconHeightKey    = &kDLGHomeIconHeightKey;
static const void *kDLGHomeIconMeasureCntKey = &kDLGHomeIconMeasureCntKey;
static const void *kDLGLiveShiftedKey       = &kDLGLiveShiftedKey;
static const void *kDLGLastAdjustTickKey    = &kDLGLastAdjustTickKey;
static const void *kDLGAdjustBurstCountKey  = &kDLGAdjustBurstCountKey;
static const void *kDLGProgressCleanSchedKey = &kDLGProgressCleanSchedKey;
static const void *kDLGDCAdjustTickKey       = &kDLGDCAdjustTickKey;
static const void *kDLGDCAdjustBurstKey      = &kDLGDCAdjustBurstKey;
static const void *kDLGDCLastTargetHKey      = &kDLGDCLastTargetHKey;
static const void *kDLGDCOrigInsetKey        = &kDLGDCOrigInsetKey;
static const void *kDLGDCLockedSizeKey       = &kDLGDCLockedSizeKey;
static const void *kDLGFeedTVCAdjustTickKey  = &kDLGFeedTVCAdjustTickKey;
static const void *kDLGFeedTVCAdjustBurstKey = &kDLGFeedTVCAdjustBurstKey;
static const void *kDLGFeedTVCLockedSizeKey  = &kDLGFeedTVCLockedSizeKey;

static void (*gOrigLayoutSubviews)(UIView *, SEL) = NULL;
static void (*gOrigBarSetHidden)(UIView *, SEL, BOOL) = NULL;
static void (*gOrigBarSetAlpha)(UIView *, SEL, CGFloat) = NULL;
static void (*gOrigUpdateSepHidden)(UIViewController *, SEL, BOOL) = NULL;
static void (*gOrigTBCViewDidLayoutSubviews)(UIViewController *, SEL) = NULL;
static void (*gOrigUpdateTabBarButtons)(UIView *, SEL, id) = NULL;
static void (*gOrigUpdateTabBarButtonsAnim)(UIView *, SEL, id, BOOL) = NULL;
static void (*gOrigSwitchLightModeDouble)(UIView *, SEL, double, id) = NULL;
static void (*gOrigSwitchLightModeFloat)(UIView *, SEL, float, id) = NULL;
static void (*gOrigFeedSetFrame)(UIView *, SEL, CGRect) = NULL;
static void (*gOrigFeedTVCViewDidLayout)(UIViewController *, SEL) = NULL;
static CGFloat (*gOrigFeedHeightForRow)(id, SEL, UITableView *, NSIndexPath *) = NULL;
static void (*gOrigFeedWillDisplayCell)(id, SEL, UITableView *, UITableViewCell *, NSIndexPath *) = NULL;
static void (*gOrigInteractionViewDidLayout)(UIViewController *, SEL) = NULL;
static void (*gOrigProgressContainerLayout)(UIView *, SEL) = NULL;
static void (*gOrigProgressContainerDidMoveToWindow)(UIView *, SEL) = NULL;
static void (*gOrigProgressContainerSetHidden)(UIView *, SEL, BOOL) = NULL;
static void (*gOrigProgressContainerSetAlpha)(UIView *, SEL, CGFloat) = NULL;
static void (*gOrigSliderLayout)(UIView *, SEL) = NULL;
static void (*gOrigDCFeedViewDidLayout)(UIViewController *, SEL) = NULL;
static void (*gOrigLivePreStreamViewDidLayout)(UIViewController *, SEL) = NULL;
static void (*gOrigLivePreStreamPrepareDisplay)(UIViewController *, SEL) = NULL;
static void (*gOrigLivePreStreamLayoutCenter)(UIViewController *, SEL) = NULL;
static void (*gOrigLivePreStreamViewDidAppear)(UIViewController *, SEL, BOOL) = NULL;
static void (*gOrigLiveSetHiddenGradient)(UIViewController *, SEL, BOOL) = NULL;
static void (*gOrigLiveUpdateBottomGradient)(UIViewController *, SEL, id, id, double) = NULL;
static void (*gOrigLiveStreamViewLayout)(UIView *, SEL) = NULL;
static void (*gOrigMallViewDidLayout)(UIViewController *, SEL) = NULL;
static BOOL gInAdapterLayout = NO;
static BOOL gInInteractionLayout = NO;
static BOOL gInFeedTVCLayout = NO;
static BOOL gInDCFeedLayout = NO;
static BOOL gInLiveShift = NO;
static BOOL gInMallLayout = NO;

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

    SEL bgHiddenSel = NSSelectorFromString(@"setBackgroundImagesHidden:");
    if ([hostBar respondsToSelector:bgHiddenSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(hostBar, bgHiddenSel, NO);
    }
}

static void DLG_RemoveAdapterFromBar(UIView *bar) {
    UITabBar *nativeBar = objc_getAssociatedObject(bar, kDLGNativeTabBarKey);
    if (nativeBar) {
        [nativeBar removeFromSuperview];
        objc_setAssociatedObject(bar, kDLGNativeTabBarKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(bar, kDLGNativeDelegateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIButton *plusOverlay = objc_getAssociatedObject(bar, kDLGPlusOverlayKey);
    if (plusOverlay) {
        [plusOverlay removeFromSuperview];
        objc_setAssociatedObject(bar, kDLGPlusOverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIImageView *plusImgView = objc_getAssociatedObject(bar, kDLGPlusImageViewKey);
    if (plusImgView) {
        [plusImgView removeFromSuperview];
        objc_setAssociatedObject(bar, kDLGPlusImageViewKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    objc_setAssociatedObject(bar, kDLGHomeIconHeightKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(bar, kDLGHomeIconMeasureCntKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    DLG_RestoreViewStates(bar);
}

static BOOL DLG_ColorIsClear(UIColor *color) {
    if (!color) return YES;
    CGFloat a = 0.0;
    if ([color getRed:NULL green:NULL blue:NULL alpha:&a]) return a <= 0.001;
    if ([color getWhite:NULL alpha:&a]) return a <= 0.001;
    return [color isEqual:[UIColor clearColor]];
}

static BOOL DLG_IsDarkCGColor(CGColorRef cg) {
    if (!cg) return NO;
    CGFloat a = CGColorGetAlpha(cg);
    if (a <= 0.04) return NO;
    const CGFloat *c = CGColorGetComponents(cg);
    size_t n = CGColorGetNumberOfComponents(cg);
    if (!c || n == 0) return NO;
    CGFloat luma = 1.0;
    if (n == 2) {
        luma = c[0];
    } else if (n >= 3) {
        luma = 0.299 * c[0] + 0.587 * c[1] + 0.114 * c[2];
    }
    return luma < 0.35;
}

static BOOL DLG_ColorIsDark(UIColor *color) {
    if (!color || DLG_ColorIsClear(color)) return NO;
    CGFloat r = 0, g = 0, b = 0, w = 0, a = 0;
    if ([color getRed:&r green:&g blue:&b alpha:&a]) {
        if (a <= 0.04) return NO;
        return (0.299 * r + 0.587 * g + 0.114 * b) < 0.35;
    }
    if ([color getWhite:&w alpha:&a]) {
        if (a <= 0.04) return NO;
        return w < 0.35;
    }
    return DLG_IsDarkCGColor(color.CGColor);
}

static BOOL DLG_HasNonIdentityTransform(UIView *view) {
    UIView *cur = view;
    NSUInteger steps = 0;
    while (cur && steps < 14) {
        if (!CGAffineTransformIsIdentity(cur.transform)) return YES;
        if (!CATransform3DIsIdentity(cur.layer.transform)) return YES;
        NSArray<NSString *> *animKeys = cur.layer.animationKeys;
        if (animKeys.count > 0) {
            CALayer *pres = cur.layer.presentationLayer;
            if (pres && !CATransform3DIsIdentity(pres.transform)) return YES;
            for (NSString *key in animKeys) {
                if ([key rangeOfString:@"transform" options:NSCaseInsensitiveSearch].location != NSNotFound ||
                    [key rangeOfString:@"scale" options:NSCaseInsensitiveSearch].location != NSNotFound) {
                    return YES;
                }
            }
        }
        cur = cur.superview;
        steps++;
    }
    return NO;
}

static BOOL DLG_IsVCInTransition(UIViewController *vc) {
    UIViewController *cur = vc;
    NSUInteger steps = 0;
    SEL transSel = NSSelectorFromString(@"isViewTransitionInProgress");
    while (cur && steps < 10) {
        if (cur.transitionCoordinator != nil) return YES;
        if (cur.isBeingPresented || cur.isBeingDismissed) return YES;
        if ([cur respondsToSelector:transSel]) {
            if (((BOOL (*)(id, SEL))objc_msgSend)(cur, transSel)) {
                return YES;
            }
        }
        cur = cur.parentViewController;
        steps++;
    }
    return NO;
}

static BOOL DLG_IsResponderVCInTransition(UIView *view) {
    UIResponder *r = view;
    NSUInteger steps = 0;
    while (r && steps < 8) {
        if ([r isKindOfClass:[UIViewController class]]) {
            return DLG_IsVCInTransition((UIViewController *)r);
        }
        r = r.nextResponder;
        steps++;
    }
    return NO;
}

static BOOL DLG_ShouldSkipFeedOverlaySubtree(UIView *sub) {
    if (!sub) return YES;
    NSString *cls = NSStringFromClass([sub class]);
    NSString *vcCls = [sub.nextResponder isKindOfClass:[UIViewController class]]
        ? NSStringFromClass([sub.nextResponder class]) : @"";
    NSArray<NSString *> *skipTokens = @[
        @"Interaction", @"Sticker", @"Element", @"Gradient", @"Progress",
        @"Comment", @"Panel", @"Input", @"Pinch", @"Pure", @"Zoom"
    ];
    for (NSString *tok in skipTokens) {
        if ([cls containsString:tok] || (vcCls.length > 0 && [vcCls containsString:tok])) {
            return YES;
        }
    }
    return NO;
}

@interface DLGFloatingTabBar : UITabBar
@end

@implementation DLGFloatingTabBar
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || !self.userInteractionEnabled || self.alpha <= 0.01) {
        return nil;
    }
    CGRect btnUnion = CGRectZero;
    BOOL hasBtns = NO;
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:self];
    NSUInteger vis = 0;
    while (q.count > 0 && vis < 96) {
        UIView *v = q.firstObject;
        [q removeObjectAtIndex:0];
        vis++;
        if (v != self && !v.hidden && v.alpha > 0.05) {
            NSString *cls = NSStringFromClass([v class]);
            if ([cls containsString:@"_UITabButton"] ||
                [cls containsString:@"_UITabBarButton"]) {
                CGRect r = [v convertRect:v.bounds toView:self];
                if (!CGRectIsEmpty(r) && r.size.width > 12.0 && r.size.height > 12.0) {
                    btnUnion = hasBtns ? CGRectUnion(btnUnion, r) : r;
                    hasBtns = YES;
                    continue;
                }
            }
        }
        [q addObjectsFromArray:v.subviews];
    }
    CGRect hitZone;
    if (hasBtns) {
        // Keep >= 5pt clearance at top edge so bottom progress bar drags never get stolen
        hitZone = CGRectMake(btnUnion.origin.x - 4.0,
                             MAX(5.0, btnUnion.origin.y + 1.0),
                             btnUnion.size.width + 8.0,
                             btnUnion.size.height + 2.0);
    } else {
        hitZone = CGRectMake(16.0, 5.0, MAX(0.0, self.bounds.size.width - 32.0), 56.0);
    }
    if (!CGRectContainsPoint(hitZone, point)) {
        return nil;
    }
    return [super hitTest:point withEvent:event];
}
@end

static void DLG_ForceHideBackdropView(UIView *hostBar, UIView *target) {
    if (!target || target == hostBar || target.tag == DLGNativeTabBarTag) return;
    DLG_SaveViewState(hostBar, target);
    if (target.opaque) target.opaque = NO;
    if (!DLG_ColorIsClear(target.backgroundColor)) target.backgroundColor = [UIColor clearColor];
    if (target.layer.backgroundColor != NULL) target.layer.backgroundColor = NULL;
    if (!target.hidden) target.hidden = YES;
    if (target.alpha > 0.001) target.alpha = 0.0;
    if (target.userInteractionEnabled) target.userInteractionEnabled = NO;
}

static void DLG_HideFakeTabBarTree(UIView *hostBar, UIView *fakeBar) {
    DLG_ForceHideBackdropView(hostBar, fakeBar);
    for (UIView *sub in fakeBar.subviews) {
        DLG_ForceHideBackdropView(hostBar, sub);
    }
}

static void DLG_NeutralizeExternalBackdrops(UIView *bar) {
    UIView *parent = bar.superview;
    if (!parent) return;

    Class fakeCls = NSClassFromString(@"AWEFakeTabBar");

    // 固定 2 层路径查找 AWEFakeTabBar：
    //   UILayoutContainerView -> UIKit._UITabBarContainerWrapperView -> UIKit._UITabBarContainerView -> AWEFakeTabBar
    // 不做全树 BFS，也不修改系统包装容器本身。
    for (UIView *sib in parent.subviews) {
        if (sib == bar || sib.tag == DLGNativeTabBarTag) continue;
        NSString *sibCls = NSStringFromClass([sib class]);
        if ((fakeCls && [sib isKindOfClass:fakeCls]) || [sibCls isEqualToString:@"AWEFakeTabBar"]) {
            DLG_HideFakeTabBarTree(bar, sib);
            continue;
        }
        if ([sibCls containsString:@"_UITabBarContainerWrapperView"]) {
            for (UIView *c in sib.subviews) {
                if (c == bar || c.tag == DLGNativeTabBarTag) continue;
                NSString *cCls = NSStringFromClass([c class]);
                if ([cCls containsString:@"_UITabBarContainerView"]) {
                    for (UIView *grand in c.subviews) {
                        if (grand == bar || grand.tag == DLGNativeTabBarTag) continue;
                        NSString *gCls = NSStringFromClass([grand class]);
                        if ((fakeCls && [grand isKindOfClass:fakeCls]) || [gCls isEqualToString:@"AWEFakeTabBar"]) {
                            DLG_HideFakeTabBarTree(bar, grand);
                        }
                    }
                }
            }
        }
    }
}

static void DLG_HideOriginalSubviews(UIView *bar) {
    DLG_SaveViewState(bar, bar);
    if (bar.opaque) bar.opaque = NO;
    if (!DLG_ColorIsClear(bar.backgroundColor)) bar.backgroundColor = [UIColor clearColor];
    if (bar.layer.backgroundColor != NULL) bar.layer.backgroundColor = NULL;
    if (bar.clipsToBounds) bar.clipsToBounds = NO;

    SEL bgHiddenSel = NSSelectorFromString(@"setBackgroundImagesHidden:");
    if ([bar respondsToSelector:bgHiddenSel]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(bar, bgHiddenSel, YES);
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
                if (filtered.count > 0) {
                    // tabBarButtons order need not match visual order;
                    // sort by x so index mapping cannot cross buttons.
                    [filtered sortUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
                        CGFloat ax = a.frame.origin.x, bx = b.frame.origin.x;
                        if (ax < bx) return NSOrderedAscending;
                        if (ax > bx) return NSOrderedDescending;
                        return NSOrderedSame;
                    }];
                    return filtered;
                }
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

static NSString *DLG_FirstLabelTextImpl(UIView *view, UIView *root) {
    if (view != root && (view.hidden || view.alpha <= 0.05)) return nil;
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *lbl = (UILabel *)view;
        if (lbl.text.length > 0) return lbl.text;
        if (lbl.attributedText.string.length > 0) return lbl.attributedText.string;
    }
    for (UIView *sub in view.subviews) {
        NSString *t = DLG_FirstLabelTextImpl(sub, root);
        if (t.length > 0) return t;
    }
    return nil;
}

static NSString *DLG_FirstLabelText(UIView *view) {
    return view ? DLG_FirstLabelTextImpl(view, view) : nil;
}


// Pick the label actually shown: inside button bounds, visible, nearest centre.
// Switchable buttons (朋友/商城) carry both labels; first-in-tree can be the hidden one.
static void DLG_CollectLabelViews(UIView *view, NSMutableArray<UILabel *> *out) {
    if ([view isKindOfClass:[UILabel class]]) [out addObject:(UILabel *)view];
    for (UIView *sub in view.subviews) DLG_CollectLabelViews(sub, out);
}
static BOOL gDLGAnchorVisible = NO;
static NSString *DLG_BestLabelText(UIView *btn) {
    if (!btn) return nil;
    NSMutableArray<UILabel *> *labels = [NSMutableArray array];
    DLG_CollectLabelViews(btn, labels);
    UILabel *best = nil; CGFloat bestScore = -1;
    CGPoint centre = CGPointMake(CGRectGetMidX(btn.bounds), CGRectGetMidY(btn.bounds));
    for (UILabel *lbl in labels) {
        NSString *t = lbl.text.length ? lbl.text : lbl.attributedText.string;
        if (!t.length || lbl.hidden || lbl.alpha <= 0.05) continue;
        CGRect f = [lbl convertRect:lbl.bounds toView:btn];
        if (!CGRectIntersectsRect(f, btn.bounds)) continue;
        CGFloat dx = CGRectGetMidX(f) - centre.x, dy = CGRectGetMidY(f) - centre.y;
        CGFloat score = lbl.alpha * 1000.0 - sqrt(dx*dx + dy*dy);
        if (score > bestScore) { bestScore = score; best = lbl; }
    }
    if (best) return best.text.length ? best.text : best.attributedText.string;
    return DLG_FirstLabelText(btn);
}
static BOOL DLG_IsPlusButton(UIView *btn) {
    if (!btn) return NO;
    NSString *clsName = NSStringFromClass([btn class]);
    if (clsName.length > 0 &&
        [clsName rangeOfString:@"Plus" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        return YES;
    }
    Class plusCls = NSClassFromString(@"AWENormalModeTabBarGeneralPlusButton");
    if (plusCls && [btn isKindOfClass:plusCls]) return YES;
    if (DLG_FirstLabelText(btn).length == 0) {
        SEL vcSel = NSSelectorFromString(@"viewController");
        if ([btn respondsToSelector:vcSel]) {
            @try {
                id vc = ((id (*)(id, SEL))objc_msgSend)(btn, vcSel);
                if (!vc) return YES;
            } @catch (NSException * __unused ex) {}
        }
    }
    return NO;
}

static BOOL DLG_ScanOpaqueBBox(CGImageRef srcCG, CGRect *outPxRect, BOOL *outCornersOpaque) {
    if (!srcCG) return NO;
    size_t wPx = CGImageGetWidth(srcCG);
    size_t hPx = CGImageGetHeight(srcCG);
    if (wPx < 4 || hPx < 4 || wPx > 2048 || hPx > 2048) return NO;

    uint8_t *buf = (uint8_t *)calloc(wPx * hPx, 4);
    if (!buf) return NO;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(buf, wPx, hPx, 8, wPx * 4, cs,
                                             kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    if (!ctx) {
        free(buf);
        return NO;
    }
    CGContextDrawImage(ctx, CGRectMake(0.0, 0.0, (CGFloat)wPx, (CGFloat)hPx), srcCG);
    CGContextRelease(ctx);

    size_t tl = buf[3];
    size_t tr = buf[(wPx - 1) * 4 + 3];
    size_t bl = buf[((hPx - 1) * wPx) * 4 + 3];
    size_t br = buf[((hPx - 1) * wPx + (wPx - 1)) * 4 + 3];
    if (outCornersOpaque) {
        *outCornersOpaque = (tl > 200 && tr > 200 && bl > 200 && br > 200);
    }

    size_t minX = wPx, minY = hPx, maxX = 0, maxY = 0;
    BOOL any = NO;
    for (size_t y = 0; y < hPx; y++) {
        const uint8_t *row = buf + y * wPx * 4;
        for (size_t x = 0; x < wPx; x++) {
            if (row[x * 4 + 3] > 10) {
                if (x < minX) minX = x;
                if (x > maxX) maxX = x;
                if (y < minY) minY = y;
                if (y > maxY) maxY = y;
                any = YES;
            }
        }
    }
    free(buf);
    if (!any || maxX < minX || maxY < minY) return NO;
    if (outPxRect) {
        *outPxRect = CGRectMake((CGFloat)minX, (CGFloat)minY,
                                (CGFloat)(maxX - minX + 1), (CGFloat)(maxY - minY + 1));
    }
    return YES;
}

static void DLG_SamplePlusPatch(const uint8_t *buf, size_t wPx, size_t hPx,
                                double nx, double ny,
                                double *outA, double *outL, double *outSat) {
    NSInteger cx = (NSInteger)llround(nx * (double)(wPx - 1));
    NSInteger cy = (NSInteger)llround(ny * (double)(hPx - 1));
    double sumA = 0.0, sumL = 0.0, sumSat = 0.0;
    NSInteger cnt = 0, opqCnt = 0;
    for (NSInteger dy = -1; dy <= 1; dy++) {
        NSInteger py = MIN((NSInteger)hPx - 1, MAX((NSInteger)0, cy + dy));
        for (NSInteger dx = -1; dx <= 1; dx++) {
            NSInteger px = MIN((NSInteger)wPx - 1, MAX((NSInteger)0, cx + dx));
            const uint8_t *p = buf + ((size_t)py * wPx + (size_t)px) * 4;
            uint8_t a = p[3];
            sumA += (double)a;
            cnt++;
            if (a > 24) {
                double r = MIN(1.0, (double)p[0] / (double)a);
                double g = MIN(1.0, (double)p[1] / (double)a);
                double b = MIN(1.0, (double)p[2] / (double)a);
                double mx = MAX(r, MAX(g, b));
                double mn = MIN(r, MIN(g, b));
                sumL += (0.299 * r + 0.587 * g + 0.114 * b);
                sumSat += (mx - mn);
                opqCnt++;
            }
        }
    }
    if (outA) *outA = cnt > 0 ? (sumA / (double)cnt) : 0.0;
    if (outL) *outL = opqCnt > 0 ? (sumL / (double)opqCnt) : 0.0;
    if (outSat) *outSat = opqCnt > 0 ? (sumSat / (double)opqCnt) : 0.0;
}

static UIImage *DLG_TemplateImageFromPlusCGImage(CGImageRef srcCG, CGFloat scale) {
    if (!srcCG) return nil;
    size_t wPx = CGImageGetWidth(srcCG);
    size_t hPx = CGImageGetHeight(srcCG);
    if (wPx < 4 || hPx < 4 || wPx > 2048 || hPx > 2048) return nil;

    uint8_t *buf = (uint8_t *)calloc(wPx * hPx, 4);
    if (!buf) return nil;

    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef inCtx = CGBitmapContextCreate(buf, wPx, hPx, 8, wPx * 4, cs,
                                               kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    if (!inCtx) {
        CGColorSpaceRelease(cs);
        free(buf);
        return nil;
    }
    CGContextDrawImage(inCtx, CGRectMake(0.0, 0.0, (CGFloat)wPx, (CGFloat)hPx), srcCG);
    CGContextRelease(inCtx);

    double cA = 0.0, cL = 0.0, cSat = 0.0;
    DLG_SamplePlusPatch(buf, wPx, hPx, 0.50, 0.50, &cA, &cL, &cSat);

    static const double qPts[4][2] = {
        { 0.24, 0.26 }, { 0.76, 0.26 }, { 0.24, 0.74 }, { 0.76, 0.74 }
    };
    double qASum = 0.0, qLSum = 0.0;
    NSInteger qOpqCount = 0;
    for (int k = 0; k < 4; k++) {
        double qa = 0.0, ql = 0.0;
        DLG_SamplePlusPatch(buf, wPx, hPx, qPts[k][0], qPts[k][1], &qa, &ql, NULL);
        qASum += qa;
        if (qa > 128.0) {
            qLSum += ql;
            qOpqCount++;
        }
    }
    double qAAvg = qASum * 0.25;
    double qLAvg = qOpqCount > 0 ? (qLSum / (double)qOpqCount) : 0.0;
    BOOL carveOpaquePlus = (qOpqCount >= 2 && qAAvg >= 120.0 && cA >= 120.0 && cSat < 0.35 && fabs(qLAvg - cL) >= 0.18);
    BOOL darkPlusOnBrightPill = (qLAvg > cL);

    size_t totalPx = wPx * hPx;
    for (size_t idx = 0; idx < totalPx; idx++) {
        uint8_t *p = buf + idx * 4;
        uint8_t a = p[3];
        uint8_t outA = a;
        if (carveOpaquePlus && a > 0) {
            double r = MIN(1.0, (double)p[0] / (double)a);
            double g = MIN(1.0, (double)p[1] / (double)a);
            double b = MIN(1.0, (double)p[2] / (double)a);
            double mx = MAX(r, MAX(g, b));
            double mn = MIN(r, MIN(g, b));
            double sat = mx - mn;
            double keep = 1.0;
            if (sat < 0.28) {
                double lum = 0.299 * r + 0.587 * g + 0.114 * b;
                if (darkPlusOnBrightPill) {
                    keep = (lum - (cL + 0.06)) / 0.24;
                } else {
                    keep = ((cL - 0.06) - lum) / 0.24;
                }
                if (keep < 0.0) keep = 0.0;
                if (keep > 1.0) keep = 1.0;
            }
            long scaled = llround((double)a * keep);
            outA = (uint8_t)MIN(255L, MAX(0L, scaled));
        }
        p[0] = 0;
        p[1] = 0;
        p[2] = 0;
        p[3] = outA;
    }

    CGContextRef outCtx = CGBitmapContextCreate(buf, wPx, hPx, 8, wPx * 4, cs,
                                                kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(cs);
    UIImage *tpl = nil;
    if (outCtx) {
        CGImageRef maskCG = CGBitmapContextCreateImage(outCtx);
        CGContextRelease(outCtx);
        if (maskCG) {
            tpl = [[UIImage imageWithCGImage:maskCG scale:scale orientation:UIImageOrientationUp]
                imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
            CGImageRelease(maskCG);
        }
    }
    free(buf);
    return tpl;
}

static UIImage *DLG_ExtractPlusImage(UIView *hostBar, UIView *plusBtn, BOOL *outExtracted) {
    if (outExtracted) *outExtracted = NO;
    if (plusBtn && plusBtn.bounds.size.width >= 20.0 && plusBtn.bounds.size.height >= 16.0) {
        BOOL wasHidden = plusBtn.hidden;
        CGFloat wasAlpha = plusBtn.alpha;
        UIColor *curBg = plusBtn.backgroundColor;
        UIColor *curLayerColor = plusBtn.layer.backgroundColor ? [UIColor colorWithCGColor:plusBtn.layer.backgroundColor] : nil;
        NSMutableArray<NSDictionary *> *savedSubs = [NSMutableArray array];
        @try {
            if (hostBar) {
                NSMapTable<UIView *, NSDictionary *> *savedMap = objc_getAssociatedObject(hostBar, kDLGSavedStateKey);
                NSDictionary *entry = savedMap ? [savedMap objectForKey:plusBtn] : nil;
                if (entry) {
                    id origBg = entry[@"bg"];
                    id origLayerBg = entry[@"layerBg"];
                    if (origBg && origBg != [NSNull null]) {
                        plusBtn.backgroundColor = (UIColor *)origBg;
                    }
                    if (origLayerBg && origLayerBg != [NSNull null]) {
                        plusBtn.layer.backgroundColor = ((UIColor *)origLayerBg).CGColor;
                    }
                }
            }
            if (wasHidden) plusBtn.hidden = NO;
            if (wasAlpha < 0.99) plusBtn.alpha = 1.0;

            NSMutableArray<UIView *> *aq = [NSMutableArray arrayWithArray:plusBtn.subviews];
            while (aq.count > 0) {
                UIView *av = aq.firstObject;
                [aq removeObjectAtIndex:0];
                NSString *acls = NSStringFromClass([av class]);
                if ([acls containsString:@"Badge"] || [acls containsString:@"TransitionBackground"]) {
                    continue;
                }
                if (av.hidden || av.alpha < 0.99) {
                    [savedSubs addObject:@{
                        @"v": av,
                        @"h": @(av.hidden),
                        @"a": @(av.alpha)
                    }];
                    if (av.hidden) av.hidden = NO;
                    if (av.alpha < 0.99) av.alpha = 1.0;
                }
                [aq addObjectsFromArray:av.subviews];
            }

            CGFloat scale = UIScreen.mainScreen.scale;
            if (scale < 1.0) scale = 3.0;
            CGSize boundsSize = plusBtn.bounds.size;
            UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
            fmt.opaque = NO;
            fmt.scale = scale;
            UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:boundsSize format:fmt];
            UIImage *rendered = [r imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
                [plusBtn.layer renderInContext:ctx.CGContext];
            }];

            CGRect pxRect = CGRectZero;
            BOOL cornersOpaque = NO;
            BOOL ok = DLG_ScanOpaqueBBox(rendered.CGImage, &pxRect, &cornersOpaque);
            if (ok && cornersOpaque) {
                // Full-button opaque background came from host container; clear it and capture inner icon.
                plusBtn.backgroundColor = [UIColor clearColor];
                plusBtn.layer.backgroundColor = NULL;
                rendered = [r imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
                    [plusBtn.layer renderInContext:ctx.CGContext];
                }];
                pxRect = CGRectZero;
                cornersOpaque = NO;
                ok = DLG_ScanOpaqueBBox(rendered.CGImage, &pxRect, &cornersOpaque);
            }

            if (ok && !cornersOpaque && rendered.CGImage) {
                CGFloat wPx = (CGFloat)CGImageGetWidth(rendered.CGImage);
                CGFloat hPx = (CGFloat)CGImageGetHeight(rendered.CGImage);
                CGFloat pad = ceil(scale);
                CGRect padded = CGRectIntersection(
                    CGRectMake(0.0, 0.0, wPx, hPx),
                    CGRectInset(pxRect, -pad, -pad));
                CGFloat ptW = padded.size.width / scale;
                CGFloat ptH = padded.size.height / scale;
                if (ptW >= 14.0 && ptH >= 12.0) {
                    CGImageRef cropped = CGImageCreateWithImageInRect(rendered.CGImage, padded);
                    if (cropped) {
                        UIImage *outImg = DLG_TemplateImageFromPlusCGImage(cropped, scale);
                        if (!outImg) {
                            outImg = [[UIImage imageWithCGImage:cropped scale:scale orientation:UIImageOrientationUp]
                                imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
                        }
                        CGImageRelease(cropped);
                        if (outExtracted) *outExtracted = YES;
                        return outImg;
                    }
                }
            }
        } @catch (NSException * __unused ex) {
        } @finally {
            for (NSDictionary *entry in savedSubs) {
                UIView *av = entry[@"v"];
                av.hidden = [entry[@"h"] boolValue];
                av.alpha = [entry[@"a"] doubleValue];
            }
            plusBtn.hidden = wasHidden;
            plusBtn.alpha = wasAlpha;
            plusBtn.backgroundColor = curBg;
            plusBtn.layer.backgroundColor = curLayerColor ? curLayerColor.CGColor : NULL;
        }
    }

    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:20.0
                                                                                      weight:UIImageSymbolWeightSemibold];
    UIImage *sym = [UIImage systemImageNamed:@"plus.app.fill" withConfiguration:cfg];
    return [sym imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *DLG_TransparentSpacerImage(CGSize size) {
    CGSize sz = CGSizeMake(MAX(28.0, ceil(size.width)), MAX(22.0, ceil(size.height)));
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    fmt.scale = 1.0;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt];
    UIImage *blank = [r imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
        (void)ctx;
    }];
    return [blank imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}

static CGRect DLG_FindSlotRectInNativeBar(UITabBar *nativeBar, NSUInteger slotIdx, NSUInteger totalCount, UIView *hostContainer, CGRect fallbackBarFrame) {
    if (nativeBar && hostContainer && totalCount > 0 && slotIdx < totalCount) {
        NSMutableArray<NSValue *> *rects = [NSMutableArray array];
        NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:nativeBar];
        NSUInteger vis = 0;
        while (q.count > 0 && vis < 96) {
            UIView *v = q.firstObject;
            [q removeObjectAtIndex:0];
            vis++;
            if (v != nativeBar && !v.hidden && v.alpha > 0.05) {
                NSString *cls = NSStringFromClass([v class]);
                if ([cls containsString:@"_UITabButton"] ||
                    [cls containsString:@"_UITabBarButton"]) {
                    CGRect r = [v convertRect:v.bounds toView:hostContainer];
                    if (r.size.width > 12.0 && r.size.height > 12.0) {
                        [rects addObject:[NSValue valueWithCGRect:r]];
                    }
                    continue;
                }
            }
            [q addObjectsFromArray:v.subviews];
        }
        if (rects.count > 0) {
            [rects sortUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) {
                CGFloat ax = CGRectGetMinX([a CGRectValue]);
                CGFloat bx = CGRectGetMinX([b CGRectValue]);
                if (ax < bx) return NSOrderedAscending;
                if (ax > bx) return NSOrderedDescending;
                return NSOrderedSame;
            }];
            NSMutableArray<NSValue *> *dedup = [NSMutableArray array];
            for (NSValue *val in rects) {
                CGRect r = [val CGRectValue];
                if (dedup.count == 0) {
                    [dedup addObject:val];
                } else {
                    CGRect prev = [dedup.lastObject CGRectValue];
                    if (fabs(r.origin.x - prev.origin.x) >= 4.0) {
                        [dedup addObject:val];
                    }
                }
            }
            if (dedup.count == totalCount && slotIdx < dedup.count) {
                return [dedup[slotIdx] CGRectValue];
            }
        }
    }
    CGFloat horizPad = (fallbackBarFrame.size.width > 340.0) ? 21.0 : 12.0;
    CGFloat platterW = MAX(40.0, fallbackBarFrame.size.width - horizPad * 2.0);
    CGFloat itemW = platterW / (CGFloat)MAX((NSUInteger)1, totalCount);
    return CGRectMake(fallbackBarFrame.origin.x + horizPad + itemW * slotIdx,
                      fallbackBarFrame.origin.y + 4.0,
                      itemW, 54.0);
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


// Titles follow system language (Apple locale), keyed by host title.
static NSString *DLG_LocalizedTitle(NSString *hostTitle) {
    NSString *lang = NSLocale.preferredLanguages.firstObject ?: @"zh-Hans";
    NSDictionary *table = nil;
    if ([lang hasPrefix:@"zh-Hant"] || [lang hasPrefix:@"zh-TW"] || [lang hasPrefix:@"zh-HK"]) {
        table = @{@"首页":@"首頁", @"朋友":@"朋友", @"商城":@"商城", @"消息":@"訊息", @"我":@"我", @"关注":@"關注", @"同城":@"同城"};
    } else if ([lang hasPrefix:@"zh"]) {
        return hostTitle;
    } else if ([lang hasPrefix:@"ja"]) {
        table = @{@"首页":@"ホーム", @"朋友":@"友達", @"商城":@"ショップ", @"消息":@"受信箱", @"我":@"プロフィール", @"关注":@"フォロー中", @"同城":@"近く"};
    } else if ([lang hasPrefix:@"ko"]) {
        table = @{@"首页":@"홈", @"朋友":@"친구", @"商城":@"샵", @"消息":@"받은편지함", @"我":@"프로필", @"关注":@"팔로잉", @"同城":@"근처"};
    } else {
        table = @{@"首页":@"Home", @"朋友":@"Friends", @"商城":@"Shop", @"消息":@"Inbox", @"我":@"Profile", @"关注":@"Following", @"同城":@"Nearby", @"推荐":@"For You", @"精选":@"Explore", @"热点":@"Trending"};
    }
    for (NSString *key in table) {
        if ([hostTitle containsString:key]) return table[key];
    }
    return hostTitle;
}

// Clean minimal Home icon: unified rounded pentagon silhouette (no roof overhang, no chimney) + soft doorway notch.
static UIImage *DLG_HomeIconWithHeight(BOOL selected, CGFloat targetInkH) {
    CGFloat inkH = (targetInkH >= 11.0 && targetInkH <= 23.0) ? targetInkH : 17.5;
    CGSize size = CGSizeMake(24.0, 24.0);
    CGFloat strokeW = MIN(1.90, MAX(1.30, round(inkH * 0.086 * 20.0) / 20.0));
    CGFloat effInkH = selected ? MAX(10.0, inkH - 0.35) : inkH;
    CGFloat effStroke = selected ? 0.5 : strokeW;
    CGFloat pathH = MAX(8.0, effInkH - effStroke);
    CGFloat pathW = MAX(8.0, effInkH * 1.04 - effStroke);
    CGFloat cx = 12.0;
    CGFloat cy = 12.2;
    CGFloat halfW = pathW * 0.5;
    CGFloat topY = cy - pathH * 0.5;
    CGFloat botY = cy + pathH * 0.5;
    CGFloat shoulderY = topY + pathH * 0.385;
    CGFloat doorHalfW = pathW * 0.165;
    CGFloat doorTopY = botY - pathH * 0.36;
    CGFloat rPeak = pathH * 0.11;
    CGFloat rOuter = pathH * 0.09;
    CGFloat rFoot = pathH * 0.055;
    CGFloat rArch = pathW * 0.145;

    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.opaque = NO;
    fmt.scale = 0.0;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:size format:fmt];
    UIImage *img = [r imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
        (void)ctx;
        CGMutablePathRef cgPath = CGPathCreateMutable();
        CGPathMoveToPoint(cgPath, NULL, cx - halfW * 0.5, (topY + shoulderY) * 0.5);
        CGPathAddArcToPoint(cgPath, NULL, cx, topY, cx + halfW, shoulderY, rPeak);
        CGPathAddArcToPoint(cgPath, NULL, cx + halfW, shoulderY, cx + halfW, botY, rOuter);
        CGPathAddArcToPoint(cgPath, NULL, cx + halfW, botY, cx + doorHalfW, botY, rOuter);
        CGPathAddArcToPoint(cgPath, NULL, cx + doorHalfW, botY, cx + doorHalfW, doorTopY, rFoot);
        CGPathAddArcToPoint(cgPath, NULL, cx + doorHalfW, doorTopY, cx - doorHalfW, doorTopY, rArch);
        CGPathAddArcToPoint(cgPath, NULL, cx - doorHalfW, doorTopY, cx - doorHalfW, botY, rArch);
        CGPathAddArcToPoint(cgPath, NULL, cx - doorHalfW, botY, cx - halfW, botY, rFoot);
        CGPathAddArcToPoint(cgPath, NULL, cx - halfW, botY, cx - halfW, shoulderY, rOuter);
        CGPathAddArcToPoint(cgPath, NULL, cx - halfW, shoulderY, cx, topY, rOuter);
        CGPathCloseSubpath(cgPath);

        UIBezierPath *path = [UIBezierPath bezierPathWithCGPath:cgPath];
        CGPathRelease(cgPath);
        path.lineCapStyle = kCGLineCapRound;
        path.lineJoinStyle = kCGLineJoinRound;

        [[UIColor blackColor] set];
        if (selected) {
            path.lineWidth = effStroke;
            [path fill];
            [path stroke];
        } else {
            path.lineWidth = effStroke;
            [path stroke];
        }
    }];
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *DLG_SymbolForDouyinTabTitle(NSString *title, BOOL selected, CGFloat homeInkH) {
    NSString *name = nil;
    if ([title containsString:@"返回"]) {
        name = selected ? @"arrow.uturn.backward.circle.fill" : @"arrow.uturn.backward";
    } else if ([title containsString:@"刷新"]) {
        name = @"arrow.clockwise";
    } else if ([title containsString:@"首页"]) {
        return DLG_HomeIconWithHeight(selected, homeInkH);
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
    } else if ([title containsString:@"精选"]) {
        name = @"sparkles";
    } else if ([title containsString:@"同城"]) {
        name = selected ? @"location.fill" : @"location";
    } else if ([title containsString:@"热点"]) {
        name = selected ? @"flame.fill" : @"flame";
    } else if ([title containsString:@"关注"]) {
        name = selected ? @"person.crop.circle.fill" : @"person.crop.circle";
    }
    return name ? [UIImage systemImageNamed:name] : DLG_HomeIconWithHeight(selected, homeInkH);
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

static void DLG_SyncPlusOverlayTint(UIView *bar, UITabBar *nativeBar) {
    if (!bar || !nativeBar) return;
    UIButton *plusOverlay = objc_getAssociatedObject(bar, kDLGPlusOverlayKey);
    UIImageView *plusImgView = objc_getAssociatedObject(bar, kDLGPlusImageViewKey);
    if (plusOverlay && plusOverlay.overrideUserInterfaceStyle != nativeBar.overrideUserInterfaceStyle) {
        plusOverlay.overrideUserInterfaceStyle = nativeBar.overrideUserInterfaceStyle;
    }
    if (plusImgView) {
        if (plusImgView.overrideUserInterfaceStyle != nativeBar.overrideUserInterfaceStyle) {
            plusImgView.overrideUserInterfaceStyle = nativeBar.overrideUserInterfaceStyle;
        }
        UIColor *targetTint = nativeBar.unselectedItemTintColor ?: [UIColor secondaryLabelColor];
        if (![plusImgView.tintColor isEqual:targetTint]) {
            plusImgView.tintColor = targetTint;
        }
    }
}

static void DLG_ApplyThemeToNativeTabBar(UIView *hostBar, UITabBar *nativeBar, double progressOverride) {
    BOOL isLight = DLG_ResolveIsLightMode(hostBar, progressOverride);
    UIUserInterfaceStyle targetStyle = isLight ? UIUserInterfaceStyleLight : UIUserInterfaceStyleDark;
    UIColor *targetTint = isLight ? [UIColor blackColor] : [UIColor whiteColor];
    UIColor *targetUnselected = isLight
        ? [[UIColor blackColor] colorWithAlphaComponent:0.55]
        : [[UIColor whiteColor] colorWithAlphaComponent:0.68];

    if (nativeBar.overrideUserInterfaceStyle != targetStyle) {
        nativeBar.overrideUserInterfaceStyle = targetStyle;
    }
    if (![nativeBar.tintColor isEqual:targetTint]) {
        nativeBar.tintColor = targetTint;
    }
    if (![nativeBar.unselectedItemTintColor isEqual:targetUnselected]) {
        nativeBar.unselectedItemTintColor = targetUnselected;
    }
    DLG_SyncPlusOverlayTint(hostBar, nativeBar);
}

static BOOL DLG_InvokeControlEventIfPresent(UIControl *ctrl, UIControlEvents event) {
    BOOL fired = NO;
    @try {
        for (id target in ctrl.allTargets) {
            NSArray<NSString *> *actions = [ctrl actionsForTarget:target forControlEvent:event];
            for (NSString *actName in actions) {
                SEL sel = NSSelectorFromString(actName);
                if (!sel || ![target respondsToSelector:sel]) continue;
                NSMethodSignature *sig = [target methodSignatureForSelector:sel];
                if (!sig) continue;
                if (sig.numberOfArguments == 2) {
                    ((void (*)(id, SEL))objc_msgSend)(target, sel);
                    fired = YES;
                } else if (sig.numberOfArguments == 3) {
                    const char *argType = [sig getArgumentTypeAtIndex:2];
                    if (argType && argType[0] == '@') {
                        ((void (*)(id, SEL, id))objc_msgSend)(target, sel, ctrl);
                        fired = YES;
                    }
                }
            }
        }
    } @catch (NSException * __unused ex) {
    }
    return fired;
}

static BOOL DLG_InvokeDirectSelectorIfVoid(id target, NSString *selName) {
    if (!target || selName.length == 0) return NO;
    SEL sel = NSSelectorFromString(selName);
    if (!sel || ![target respondsToSelector:sel]) return NO;
    @try {
        NSMethodSignature *sig = [target methodSignatureForSelector:sel];
        if (!sig || sig.numberOfArguments != 2) return NO;
        ((void (*)(id, SEL))objc_msgSend)(target, sel);
        return YES;
    } @catch (NSException * __unused ex) {
        return NO;
    }
}

static BOOL DLG_InvokeNonAnalyticsGestures(UIView *btn, BOOL skipDirectTouchUpInside) {
    BOOL fired = NO;
    for (UIGestureRecognizer *gr in btn.gestureRecognizers) {
        @try {
            Ivar targetsIvar = class_getInstanceVariable([UIGestureRecognizer class], "_targets");
            if (!targetsIvar) continue;
            id targets = object_getIvar(gr, targetsIvar);
            if (![targets isKindOfClass:[NSArray class]]) continue;
            for (id container in (NSArray *)targets) {
                Ivar tIvar = class_getInstanceVariable([container class], "_target");
                Ivar aIvar = class_getInstanceVariable([container class], "_action");
                if (!tIvar || !aIvar) continue;
                const char *aEnc = ivar_getTypeEncoding(aIvar);
                if (!aEnc || aEnc[0] != ':') continue;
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
                    [tName containsString:@"_UISelectionInteraction"] ||
                    [tName containsString:@"_UITabBarVisualProvider"]) {
                    continue;
                }
                if (skipDirectTouchUpInside && target == btn && [aName isEqualToString:@"onTouchUpInside"]) {
                    continue;
                }
                BOOL isTapLike = ([aName containsString:@"TouchUpInside"] ||
                                  [aName containsString:@"Click"] ||
                                  [aName containsString:@"Tap"] ||
                                  [aName containsString:@"Select"]);
                if (!isTapLike) continue;
                if (![target respondsToSelector:action]) continue;
                NSMethodSignature *sig = [target methodSignatureForSelector:action];
                if (!sig) continue;
                if (sig.numberOfArguments == 2) {
                    ((void (*)(id, SEL))objc_msgSend)(target, action);
                    fired = YES;
                } else if (sig.numberOfArguments == 3) {
                    const char *argType = [sig getArgumentTypeAtIndex:2];
                    if (argType && argType[0] == '@') {
                        ((void (*)(id, SEL, id))objc_msgSend)(target, action, gr);
                        fired = YES;
                    }
                }
            }
        } @catch (NSException * __unused ex) {
        }
    }
    return fired;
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
        if (DLG_InvokeDirectSelectorIfVoid(btn, @"buttonClicked")) return;
        if (DLG_InvokeDirectSelectorIfVoid(btn, @"onTouchUpInside")) return;
        DLG_InvokeNonAnalyticsGestures(btn, NO);
        return;
    }

    UITabBarController *tbc = DLG_FindOwningTabBarController(hostBar);
    NSUInteger prevVCIdx = tbc ? tbc.selectedIndex : NSNotFound;
    NSInteger targetVCIdx = DLG_MappedVCIndexForButton(tbc, buttons, tappedIdx);

    // 1. 抖音 38.4.0 的 AWENormalModeTabBarGeneralButton 真实点击入口是无参方法 onTouchUpInside（挂在手势识别器上）
    BOOL firedDirect = DLG_InvokeDirectSelectorIfVoid(btn, @"onTouchUpInside");
    if (tbc && tbc.selectedIndex != prevVCIdx) {
        objc_setAssociatedObject(hostBar, kDLGLastObservedVCKey, @(tbc.selectedIndex), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    // 2. 若没有直接 onTouchUpInside，再尝试 UIControl 单事件与白名单手势目标
    BOOL firedAlt = NO;
    if (!firedDirect && [btn isKindOfClass:[UIControl class]]) {
        UIControl *ctrl = (UIControl *)btn;
        firedAlt = DLG_InvokeControlEventIfPresent(ctrl, UIControlEventTouchUpInside);
        if (!firedAlt || (tbc && tbc.selectedIndex == prevVCIdx)) {
            firedAlt = DLG_InvokeControlEventIfPresent(ctrl, UIControlEventTouchDown) || firedAlt;
        }
        if (tbc && tbc.selectedIndex != prevVCIdx) {
            objc_setAssociatedObject(hostBar, kDLGLastObservedVCKey, @(tbc.selectedIndex), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
    }

    if (!firedDirect) {
        firedAlt = DLG_InvokeNonAnalyticsGestures(btn, NO) || firedAlt;
        if (tbc && tbc.selectedIndex != prevVCIdx) {
            objc_setAssociatedObject(hostBar, kDLGLastObservedVCKey, @(tbc.selectedIndex), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
    }

    // 3. 兜底切换：若目标 Tab 与当前不同且未同步变化，稍等 80ms 避开异步切换竞态；仍未变再直接切 selectedIndex
    if (tbc && targetVCIdx != NSNotFound && targetVCIdx >= 0 && targetVCIdx < (NSInteger)tbc.viewControllers.count) {
        if ((NSUInteger)targetVCIdx == prevVCIdx) {
            return;
        }
        if (!firedDirect && !firedAlt) {
            tbc.selectedIndex = (NSUInteger)targetVCIdx;
            objc_setAssociatedObject(hostBar, kDLGLastObservedVCKey, @(tbc.selectedIndex), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return;
        }
        __weak UITabBarController *weakTBC = tbc;
        __weak UIView *weakBar = hostBar;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            UITabBarController *curTBC = weakTBC;
            UIView *curBar = weakBar;
            if (!curTBC || !curBar || !DLG_IsEnabled()) return;
            if (curTBC.selectedIndex == prevVCIdx && (NSUInteger)targetVCIdx < curTBC.viewControllers.count) {
                curTBC.selectedIndex = (NSUInteger)targetVCIdx;
                objc_setAssociatedObject(curBar, kDLGLastObservedVCKey, @(curTBC.selectedIndex), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
        });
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

static BOOL DLG_IsOnRootTabScreen(UIView *bar, UITabBarController *tbc);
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

@interface DLGNativeTabBarDelegate : NSObject <UITabBarDelegate, UIGestureRecognizerDelegate>
@property (nonatomic, weak) UIView *hostBar;
@end

// Proxy long-press recognizer attached to the ORIGINAL Douyin button.
// The host handler reads recognizer.view/state/location; forwarding our
// native-bar recognizer gave it the wrong view and coordinates, and
// only Began was ever sent. This proxy mirrors the full sequence in
// the original button's coordinate space.
@interface DLGProxyLongPressRecognizer : UILongPressGestureRecognizer
@property (nonatomic) UIGestureRecognizerState proxyState;
@property (nonatomic) CGPoint proxyLocationInWindow;
@end

@implementation DLGProxyLongPressRecognizer
- (UIGestureRecognizerState)state { return self.proxyState; }
- (CGPoint)locationInView:(UIView *)view {
    if (!view) return self.proxyLocationInWindow;
    return [view convertPoint:self.proxyLocationInWindow fromView:nil];
}
@end

static const void *kDLGProxyRecognizerKey = &kDLGProxyRecognizerKey;
static const void *kDLGSuppressTapUntilKey = &kDLGSuppressTapUntilKey;
static const void *kDLGSuppressTapIdxKey = &kDLGSuppressTapIdxKey;

@implementation DLGNativeTabBarDelegate
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if ([gestureRecognizer isKindOfClass:[UILongPressGestureRecognizer class]]) {
        if (gestureRecognizer.numberOfTouches != 1) {
            return NO;
        }
        UIView *hostBar = self.hostBar;
        if (!hostBar || !DLG_IsOnRootTabScreen(hostBar, DLG_FindOwningTabBarController(hostBar))) {
            return NO;
        }
    }
    return YES;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)gestureRecognizer;
    (void)otherGestureRecognizer;
    return YES;
}

- (void)handlePlusOverlayTouchDown:(UIButton *)sender {
    UIView *hostBar = self.hostBar;
    UIImageView *imgView = hostBar ? objc_getAssociatedObject(hostBar, kDLGPlusImageViewKey) : nil;
    if (!imgView && [sender.subviews.firstObject isKindOfClass:[UIImageView class]]) {
        imgView = (UIImageView *)sender.subviews.firstObject;
    }
    if ([imgView isKindOfClass:[UIImageView class]]) {
        [UIView animateWithDuration:0.08 animations:^{
            imgView.transform = CGAffineTransformMakeScale(0.92, 0.92);
            imgView.alpha = 0.78;
        }];
    }
}

- (void)handlePlusOverlayTouchCancel:(UIButton *)sender {
    UIView *hostBar = self.hostBar;
    UIImageView *imgView = hostBar ? objc_getAssociatedObject(hostBar, kDLGPlusImageViewKey) : nil;
    if (!imgView && [sender.subviews.firstObject isKindOfClass:[UIImageView class]]) {
        imgView = (UIImageView *)sender.subviews.firstObject;
    }
    if ([imgView isKindOfClass:[UIImageView class]]) {
        [UIView animateWithDuration:0.12 animations:^{
            imgView.transform = CGAffineTransformIdentity;
            imgView.alpha = 1.0;
        }];
    }
}

- (void)handlePlusOverlayTap:(UIButton *)sender {
    [self handlePlusOverlayTouchCancel:sender];
    UIView *hostBar = self.hostBar;
    if (!hostBar) return;
    NSArray<UIView *> *buttons = DLG_OrderedTabButtons(hostBar);
    for (NSUInteger i = 0; i < buttons.count; i++) {
        if (DLG_IsPlusButton(buttons[i])) {
            DLG_TriggerDouyinButton(hostBar, buttons[i], buttons, (NSInteger)i);
            return;
        }
    }
}

- (void)tabBar:(UITabBar *)tabBar didSelectItem:(UITabBarItem *)item {
    UIView *hostBar = self.hostBar;
    if (!hostBar) return;
    NSNumber *suppressUntil = objc_getAssociatedObject(hostBar, kDLGSuppressTapUntilKey);
    NSNumber *suppressIdx = objc_getAssociatedObject(hostBar, kDLGSuppressTapIdxKey);
    if (suppressUntil && NSDate.date.timeIntervalSince1970 < suppressUntil.doubleValue &&
        (!suppressIdx || item.tag == suppressIdx.integerValue)) {
        NSNumber *lastIdx = objc_getAssociatedObject(hostBar, kDLGLastNormalIdxKey);
        NSInteger restore = lastIdx ? [lastIdx integerValue] : 0;
        if (restore >= 0 && restore < (NSInteger)tabBar.items.count) {
            tabBar.selectedItem = tabBar.items[restore];
        }
        return; // release tap after a long press must not switch tabs
    }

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

    static const double postTapDelays[3] = { 0.08, 0.25, 0.60 };
    DLG_ScheduleSync(hostBar, postTapDelays, 3);
}

static BOOL DLG_InvokeLongPressRecognizersInView(UIView *view) {
    BOOL fired = NO;
    for (UIGestureRecognizer *origGR in view.gestureRecognizers) {
        BOOL isLong = [origGR isKindOfClass:[UILongPressGestureRecognizer class]];
        @try {
            Ivar targetsIvar = class_getInstanceVariable([UIGestureRecognizer class], "_targets");
            if (!targetsIvar) continue;
            id targets = object_getIvar(origGR, targetsIvar);
            if (![targets isKindOfClass:[NSArray class]]) continue;
            for (id container in (NSArray *)targets) {
                Ivar tIvar = class_getInstanceVariable([container class], "_target");
                Ivar aIvar = class_getInstanceVariable([container class], "_action");
                if (!tIvar || !aIvar) continue;
                const char *aEnc = ivar_getTypeEncoding(aIvar);
                if (!aEnc || aEnc[0] != ':') continue;
                id target = object_getIvar(container, tIvar);
                ptrdiff_t offset = ivar_getOffset(aIvar);
                SEL action = *(SEL *)((const char *)(__bridge const void *)container + offset);
                if (!target || !action) continue;
                NSString *tName = NSStringFromClass([target class]);
                NSString *aName = NSStringFromSelector(action);
                if ([tName hasPrefix:@"BST"] ||
                    [aName containsString:@"UITracker"] ||
                    [tName containsString:@"Pointer"] ||
                    [tName containsString:@"_UISelectionInteraction"] ||
                    [tName containsString:@"_UITabBarVisualProvider"]) {
                    continue;
                }
                if (!isLong && ![aName.lowercaseString containsString:@"longpress"]) {
                    continue;
                }
                if (![target respondsToSelector:action]) continue;
                NSMethodSignature *sig = [target methodSignatureForSelector:action];
                if (!sig) continue;
                if (sig.numberOfArguments == 2) {
                    ((void (*)(id, SEL))objc_msgSend)(target, action);
                    fired = YES;
                } else if (sig.numberOfArguments == 3) {
                    const char *argType = [sig getArgumentTypeAtIndex:2];
                    if (argType && argType[0] == '@') {
                        ((void (*)(id, SEL, id))objc_msgSend)(target, action, origGR);
                        fired = YES;
                    }
                }
            }
        } @catch (NSException * __unused ex) {
        }
    }
    return fired;
}

- (void)handleNativeTabLongPress:(UILongPressGestureRecognizer *)gr {
    UIView *hostBar = self.hostBar;
    UIView *nativeView = gr.view;
    if (!hostBar || !nativeView) return;

    NSArray<UIView *> *buttons = DLG_OrderedTabButtons(hostBar);
    if (buttons.count == 0) return;

    CGPoint pt = [gr locationInView:nativeView];
    NSInteger matchedIdx = NSNotFound;

    // Native _UITabButton sets are incomplete and offset (report: pt.x=127
    // matched plus); items are equal width, so match proportionally.
    if (nativeView.bounds.size.width > 1.0) {
        NSInteger est = (NSInteger)floor((pt.x / nativeView.bounds.size.width) * (CGFloat)buttons.count);
        if (est >= 0 && est < (NSInteger)buttons.count) matchedIdx = est;
    }
    if (matchedIdx < 0 || matchedIdx >= (NSInteger)buttons.count) return;

    UIView *targetBtn = buttons[(NSUInteger)matchedIdx];
    if (gr.state == UIGestureRecognizerStateBegan) {
        objc_setAssociatedObject(hostBar, kDLGSuppressTapUntilKey,
            @(NSDate.date.timeIntervalSince1970 + 2.5),
            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(hostBar, kDLGSuppressTapIdxKey, @(matchedIdx),
            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL fired = NO;

    UITabBarController *tbc = DLG_FindOwningTabBarController(hostBar);
    SEL canSel = NSSelectorFromString(@"tabBarButtonCanHandleLongPress:");
    SEL handleSel = NSSelectorFromString(@"tabBarButtonHandleLongPress:gestureRecognizer:");
    if (tbc && [tbc respondsToSelector:handleSel]) {
        BOOL canHandle = YES;
        if (gr.state == UIGestureRecognizerStateBegan &&
            [tbc respondsToSelector:canSel]) {
            canHandle = ((BOOL (*)(id, SEL, id))objc_msgSend)(tbc, canSel, targetBtn);
        }
        if (canHandle && gr.state == UIGestureRecognizerStateBegan) {
            // Popover anchors to the original button; host may skip presenting
            // when anchor chain is hidden (朋友/商城 switcher). Unhide for session.
            gDLGAnchorVisible = YES;
            // Anchor fully visible (host may check alpha), content hidden
            // so nothing overlaps the glass bar visually.
            targetBtn.hidden = NO; targetBtn.alpha = 1.0;
            hostBar.hidden = NO; hostBar.alpha = 1.0;
            for (UIView *sub in targetBtn.subviews) sub.alpha = 0.0;
            for (UIView *sub in hostBar.subviews) {
                if (sub != targetBtn) sub.alpha = 0.0;
            }
        }
        if (canHandle) {
            DLGProxyLongPressRecognizer *proxy =
                objc_getAssociatedObject(targetBtn, kDLGProxyRecognizerKey);
            if (!proxy) {
                proxy = [[DLGProxyLongPressRecognizer alloc]
                    initWithTarget:nil action:nil];
                [targetBtn addGestureRecognizer:proxy];
                objc_setAssociatedObject(targetBtn, kDLGProxyRecognizerKey, proxy,
                                         OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            proxy.proxyState = gr.state;
            proxy.proxyLocationInWindow = [gr locationInView:nil];
            ((void (*)(id, SEL, id, id))objc_msgSend)(tbc, handleSel, targetBtn, proxy);
            fired = YES;
        }
    }
    if (gr.state == UIGestureRecognizerStateEnded ||
        gr.state == UIGestureRecognizerStateCancelled ||
        gr.state == UIGestureRecognizerStateFailed) {
        objc_setAssociatedObject(hostBar, kDLGSuppressTapUntilKey,
            @(NSDate.date.timeIntervalSince1970 + 0.35),
            OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        SEL resetSel = NSSelectorFromString(@"tabBarButtonLongPressSequenceDidReset:");
        if (tbc && [tbc respondsToSelector:resetSel]) {
            __weak UIViewController *weakTBC = tbc;
            __weak UIView *weakBtn = targetBtn;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                UIViewController *c = weakTBC; UIView *b = weakBtn;
                if (c && b) ((void (*)(id, SEL, id))objc_msgSend)(c, resetSel, b);
            });
        }
        __weak UIView *weakBar = hostBar;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            gDLGAnchorVisible = NO;
            UIView *b = weakBar;
            if (b) {
                objc_setAssociatedObject(b, kDLGHostWantsHiddenKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(b, kDLGHostWantsAlphaKey, @1.0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                DLG_ApplyAdapterToBar(b);
            }
        });
        static const double postEndDelays[5] = { 0.05, 0.15, 0.3, 0.8, 1.5 };
        DLG_ScheduleSync(hostBar, postEndDelays, 5);
    }

    if (!fired && gr.state == UIGestureRecognizerStateBegan) {
        fired = DLG_InvokeLongPressRecognizersInView(targetBtn);
    }
    if (!fired && gr.state == UIGestureRecognizerStateBegan) {
        for (UIView *sub in targetBtn.subviews) {
            if (DLG_InvokeLongPressRecognizersInView(sub)) {
                fired = YES;
            }
        }
    }
    if (!fired && gr.state == UIGestureRecognizerStateBegan) {
        fired = DLG_InvokeDirectSelectorIfVoid(targetBtn, @"onLongPress")
             || DLG_InvokeDirectSelectorIfVoid(targetBtn, @"longPressAction")
             || DLG_InvokeDirectSelectorIfVoid(targetBtn, @"handleLongPress");
    }

    if (fired && gr.state == UIGestureRecognizerStateBegan) {
        UIImpactFeedbackGenerator *fb = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        [fb impactOccurred];
        static const double postLongDelays[3] = { 0.10, 0.30, 0.70 };
        DLG_ScheduleSync(hostBar, postLongDelays, 3);
    }
}
@end

static BOOL DLG_IsOnRootTabScreen(UIView *bar, UITabBarController *tbc) {
    if (bar) {
        NSNumber *hostHidden = objc_getAssociatedObject(bar, kDLGHostWantsHiddenKey);
        if (hostHidden && hostHidden.boolValue) return NO;
        NSNumber *hostAlpha = objc_getAssociatedObject(bar, kDLGHostWantsAlphaKey);
        if (hostAlpha && hostAlpha.doubleValue <= 0.05) return NO;
        if (bar.superview && bar.frame.origin.y >= bar.superview.bounds.size.height - 1.0) {
            return NO;
        }
    }
    if (!tbc) return YES;
    if (tbc.presentedViewController != nil) return NO;
    if (tbc.navigationController && tbc.navigationController.topViewController != tbc) {
        return NO;
    }
    UIViewController *selVC = tbc.selectedViewController;
    if (selVC && selVC.presentedViewController != nil) return NO;
    if ([selVC isKindOfClass:[UINavigationController class]]) {
        if (((UINavigationController *)selVC).viewControllers.count > 1) {
            return NO;
        }
    }
    return YES;
}

static UIButton *DLG_EnsurePlusOverlay(UIView *bar, DLGNativeTabBarDelegate *delegate, UIImageView **outImgView) {
    UIButton *plusOverlay = objc_getAssociatedObject(bar, kDLGPlusOverlayKey);
    UIImageView *imgView = objc_getAssociatedObject(bar, kDLGPlusImageViewKey);
    if (!plusOverlay) {
        plusOverlay = [UIButton buttonWithType:UIButtonTypeCustom];
        plusOverlay.backgroundColor = [UIColor clearColor];
        plusOverlay.adjustsImageWhenHighlighted = NO;
        [plusOverlay addTarget:delegate action:@selector(handlePlusOverlayTouchDown:)
              forControlEvents:UIControlEventTouchDown];
        [plusOverlay addTarget:delegate action:@selector(handlePlusOverlayTouchCancel:)
              forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
        [plusOverlay addTarget:delegate action:@selector(handlePlusOverlayTap:)
              forControlEvents:UIControlEventTouchUpInside];
        objc_setAssociatedObject(bar, kDLGPlusOverlayKey, plusOverlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!imgView || imgView.superview != plusOverlay) {
        imgView = [[UIImageView alloc] init];
        imgView.contentMode = UIViewContentModeScaleAspectFit;
        imgView.tintAdjustmentMode = UIViewTintAdjustmentModeNormal;
        imgView.userInteractionEnabled = NO;
        [plusOverlay addSubview:imgView];
        objc_setAssociatedObject(bar, kDLGPlusImageViewKey, imgView, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (outImgView) *outImgView = imgView;
    return plusOverlay;
}

static void DLG_PositionPlusOverlay(UIView *bar, UITabBar *nativeBar, UIView *hostContainer,
                                    CGRect targetFrame, NSArray<UIView *> *buttons,
                                    DLGNativeTabBarDelegate *delegate, BOOL isOnRoot) {
    if (!bar || !nativeBar || !hostContainer) return;
    UIImageView *imgView = nil;
    UIButton *plusOverlay = DLG_EnsurePlusOverlay(bar, delegate, &imgView);
    NSInteger plusIdx = -1;
    for (NSUInteger i = 0; i < buttons.count; i++) {
        if (DLG_IsPlusButton(buttons[i])) { plusIdx = (NSInteger)i; break; }
    }
    if (plusIdx < 0 || buttons.count == 0 || !isOnRoot) {
        if (!plusOverlay.hidden) plusOverlay.hidden = YES;
        return;
    }

    DLG_SyncPlusOverlayTint(bar, nativeBar);

    CGRect slotRect = DLG_FindSlotRectInNativeBar(nativeBar, (NSUInteger)plusIdx, buttons.count, hostContainer, targetFrame);
    CGFloat minY = MAX(slotRect.origin.y, targetFrame.origin.y + 5.0);
    CGFloat overlayH = MAX(16.0, CGRectGetMaxY(slotRect) - minY);
    CGRect desiredOverlay = CGRectMake(slotRect.origin.x, minY, slotRect.size.width, overlayH);
    if (!CGRectEqualToRect(plusOverlay.frame, desiredOverlay)) {
        plusOverlay.frame = desiredOverlay;
    }
    if (plusOverlay.hidden) plusOverlay.hidden = NO;

    if (plusOverlay.superview != hostContainer) {
        [hostContainer insertSubview:plusOverlay aboveSubview:nativeBar];
    } else {
        NSUInteger nativeIdx = [hostContainer.subviews indexOfObjectIdenticalTo:nativeBar];
        NSUInteger plusZ = [hostContainer.subviews indexOfObjectIdenticalTo:plusOverlay];
        if (nativeIdx != NSNotFound && (plusZ == NSNotFound || plusZ < nativeIdx)) {
            [hostContainer insertSubview:plusOverlay aboveSubview:nativeBar];
        }
    }

    if (imgView) {
        CGSize imgSz = imgView.image.size;
        if (imgSz.width < 4.0 || imgSz.height < 4.0) imgSz = CGSizeMake(38.0, 28.0);
        CGFloat maxW = MAX(16.0, slotRect.size.width - 4.0);
        CGFloat maxH = MAX(16.0, slotRect.size.height - 4.0);
        CGFloat fitScale = MIN(1.0, MIN(maxW / imgSz.width, maxH / imgSz.height));
        CGSize drawSz = CGSizeMake(round(imgSz.width * fitScale * 2.0) / 2.0,
                                   round(imgSz.height * fitScale * 2.0) / 2.0);
        CGPoint centerInOverlay = CGPointMake(CGRectGetMidX(slotRect) - plusOverlay.frame.origin.x,
                                              CGRectGetMidY(slotRect) - plusOverlay.frame.origin.y);
        CGRect desiredImgFrame = CGRectMake(centerInOverlay.x - drawSz.width * 0.5,
                                            centerInOverlay.y - drawSz.height * 0.5,
                                            drawSz.width, drawSz.height);
        if (CGAffineTransformIsIdentity(imgView.transform) && !CGRectEqualToRect(imgView.frame, desiredImgFrame)) {
            imgView.frame = desiredImgFrame;
        }
    }
}

static CGFloat DLG_MeasureTabButtonIconInkHeight(UIView *tabBtn) {
    if (!tabBtn) return 0.0;
    NSMutableArray<UIView *> *imgCandidates = [NSMutableArray array];
    NSMutableArray<UIView *> *otherCandidates = [NSMutableArray array];
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:tabBtn];
    NSUInteger vis = 0;
    while (q.count > 0 && vis < 40) {
        UIView *v = q.firstObject;
        [q removeObjectAtIndex:0];
        vis++;
        if (v != tabBtn) {
            if (v.hidden || v.alpha <= 0.05) continue;
            NSString *cls = NSStringFromClass([v class]);
            if ([v isKindOfClass:[UILabel class]] || [cls containsString:@"Badge"]) continue;
            CGSize sz = v.bounds.size;
            if (sz.width >= 10.0 && sz.width <= 44.0 && sz.height >= 10.0 && sz.height <= 36.0) {
                if ([v isKindOfClass:[UIImageView class]]) {
                    [imgCandidates addObject:v];
                } else {
                    [otherCandidates addObject:v];
                }
            }
        }
        [q addObjectsFromArray:v.subviews];
    }

    NSArray<UIView *> *ordered = [imgCandidates arrayByAddingObjectsFromArray:otherCandidates];
    for (UIView *cand in ordered) {
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
        fmt.opaque = NO;
        fmt.scale = 2.0;
        UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:cand.bounds.size format:fmt];
        UIImage *rendered = [r imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
            [cand.layer renderInContext:ctx.CGContext];
        }];
        CGRect pxRect = CGRectZero;
        BOOL cornersOpaque = NO;
        BOOL ok = DLG_ScanOpaqueBBox(rendered.CGImage, &pxRect, &cornersOpaque);
        if (ok && !cornersOpaque) {
            CGFloat inkH = pxRect.size.height / 2.0;
            CGFloat inkW = pxRect.size.width / 2.0;
            if (inkH >= 10.0 && inkH <= 28.0 && inkW >= 8.0) {
                return inkH;
            }
        }
    }
    return 0.0;
}

static void DLG_SyncHomeIconSizeIfNeeded(UIView *bar, UITabBar *nativeBar, NSArray<UIView *> *buttons) {
    if (!bar || !nativeBar || !nativeBar.window || nativeBar.hidden ||
        nativeBar.bounds.size.width < 100.0 || buttons.count == 0 || nativeBar.items.count != buttons.count) {
        return;
    }
    NSInteger adjCnt = [objc_getAssociatedObject(bar, kDLGHomeIconMeasureCntKey) integerValue];
    if (adjCnt >= 4) return;

    NSInteger homeIdx = -1;
    for (NSUInteger i = 0; i < buttons.count; i++) {
        if (DLG_IsPlusButton(buttons[i])) continue;
        NSString *t = DLG_BestLabelText(buttons[i]);
        if ([t containsString:@"首页"]) {
            homeIdx = (NSInteger)i;
            break;
        }
    }
    if (homeIdx < 0 || homeIdx >= (NSInteger)nativeBar.items.count) return;

    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:nativeBar];
    NSUInteger vis = 0;
    while (q.count > 0 && vis < 96) {
        UIView *v = q.firstObject;
        [q removeObjectAtIndex:0];
        vis++;
        if (v != nativeBar && !v.hidden && v.alpha > 0.05) {
            NSString *cls = NSStringFromClass([v class]);
            if ([cls containsString:@"_UITabButton"] || [cls containsString:@"_UITabBarButton"]) {
                CGRect r = [v convertRect:v.bounds toView:nativeBar];
                if (r.size.width > 12.0 && r.size.height > 12.0) {
                    NSString *supCls = v.superview ? NSStringFromClass([v.superview class]) : @"";
                    BOOL isSelectedCopy = [supCls containsString:@"SelectedContentView"];
                    [entries addObject:@{ @"x": @(r.origin.x), @"sel": @(isSelectedCopy), @"v": v }];
                }
                continue;
            }
        }
        [q addObjectsFromArray:v.subviews];
    }
    if (entries.count == 0) return;

    [entries sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        double ax = [a[@"x"] doubleValue];
        double bx = [b[@"x"] doubleValue];
        if (ax < bx) return NSOrderedAscending;
        if (ax > bx) return NSOrderedDescending;
        return NSOrderedSame;
    }];

    NSMutableArray<NSMutableArray<NSDictionary *> *> *columns = [NSMutableArray array];
    for (NSDictionary *e in entries) {
        double ex = [e[@"x"] doubleValue];
        if (columns.count == 0) {
            [columns addObject:[NSMutableArray arrayWithObject:e]];
        } else {
            double refX = [columns.lastObject.firstObject[@"x"] doubleValue];
            if (fabs(ex - refX) < 10.0) {
                [columns.lastObject addObject:e];
            } else {
                [columns addObject:[NSMutableArray arrayWithObject:e]];
            }
        }
    }
    if (columns.count != buttons.count) return;

    CGFloat homeMeasuredH = 0.0;
    NSMutableArray<NSNumber *> *siblingHeights = [NSMutableArray array];
    for (NSUInteger c = 0; c < columns.count; c++) {
        if (DLG_IsPlusButton(buttons[c])) continue;
        NSArray<NSDictionary *> *col = columns[c];
        NSDictionary *chosen = col.firstObject;
        for (NSDictionary *cand in col) {
            if (![cand[@"sel"] boolValue]) {
                chosen = cand;
                break;
            }
        }
        CGFloat inkH = DLG_MeasureTabButtonIconInkHeight(chosen[@"v"]);
        if (inkH <= 0.0) {
            for (NSDictionary *cand in col) {
                if (cand == chosen) continue;
                inkH = DLG_MeasureTabButtonIconInkHeight(cand[@"v"]);
                if (inkH > 0.0) break;
            }
        }
        if (inkH > 0.0) {
            if ((NSInteger)c == homeIdx) {
                homeMeasuredH = inkH;
            } else {
                [siblingHeights addObject:@(inkH)];
            }
        }
    }

    if (homeMeasuredH <= 0.0 || siblingHeights.count < 2) return;
    [siblingHeights sortUsingSelector:@selector(compare:)];
    NSUInteger mid = siblingHeights.count / 2;
    CGFloat siblingMedianH = (siblingHeights.count % 2 == 1)
        ? (CGFloat)[siblingHeights[mid] doubleValue]
        : (CGFloat)(([siblingHeights[mid - 1] doubleValue] + [siblingHeights[mid] doubleValue]) * 0.5);

    if (fabs(homeMeasuredH - siblingMedianH) <= 0.45) return;

    NSNumber *curNum = objc_getAssociatedObject(bar, kDLGHomeIconHeightKey);
    CGFloat curTargetH = (curNum && curNum.doubleValue >= 11.0) ? (CGFloat)curNum.doubleValue : 17.5;
    CGFloat nextTargetH = round((curTargetH * (siblingMedianH / homeMeasuredH)) * 2.0) / 2.0;
    nextTargetH = MIN(23.0, MAX(12.0, nextTargetH));
    if (fabs(nextTargetH - curTargetH) < 0.4) return;

    objc_setAssociatedObject(bar, kDLGHomeIconHeightKey, @(nextTargetH), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(bar, kDLGHomeIconMeasureCntKey, @(adjCnt + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UITabBarItem *homeItem = nativeBar.items[(NSUInteger)homeIdx];
    homeItem.image = DLG_HomeIconWithHeight(NO, nextTargetH);
    homeItem.selectedImage = DLG_HomeIconWithHeight(YES, nextTargetH);
    [nativeBar setNeedsLayout];
}

static void DLG_ApplyAdapterToBar(UIView *bar) {
    if (gInAdapterLayout) return;
    if (!bar || !bar.superview || bar.bounds.size.width <= 40.0 || bar.bounds.size.height <= 20.0) {
        return;
    }

    gInAdapterLayout = YES;
    @try {
        if (!DLG_IsEnabled()) {
            DLG_RemoveAdapterFromBar(bar);
            return;
        }

        UITabBarController *tbc = DLG_FindOwningTabBarController(bar);
        BOOL isOnRoot = DLG_IsOnRootTabScreen(bar, tbc);
        UIView *hostContainer = bar.superview;

        if (!gDLGAnchorVisible) {
            DLG_HideOriginalSubviews(bar);
            if (!bar.hidden) bar.hidden = YES;
            if (bar.alpha > 0.001) bar.alpha = 0.0;
            if (bar.userInteractionEnabled) bar.userInteractionEnabled = NO;
        }

        UITabBar *nativeBar = objc_getAssociatedObject(bar, kDLGNativeTabBarKey);
        DLGNativeTabBarDelegate *delegate = objc_getAssociatedObject(bar, kDLGNativeDelegateKey);
        BOOL createdNow = NO;

        CGRect targetFrame = bar.frame;
        if (targetFrame.size.width <= 40.0 || targetFrame.size.height < 49.0) {
            CGFloat cw = hostContainer.bounds.size.width;
            CGFloat ch = hostContainer.bounds.size.height;
            targetFrame = CGRectMake(0.0, MAX(0.0, ch - 83.0), cw, 83.0);
        }

        if (!nativeBar) {
            createdNow = YES;
            nativeBar = [[DLGFloatingTabBar alloc] initWithFrame:targetFrame];
            nativeBar.tag = DLGNativeTabBarTag;
            nativeBar.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
            nativeBar.opaque = NO;
            nativeBar.backgroundColor = nil;
            nativeBar.layer.backgroundColor = NULL;
            nativeBar.barTintColor = nil;
            nativeBar.shadowImage = [UIImage new];
            nativeBar.translucent = YES;
            nativeBar.clipsToBounds = NO;

            delegate = [[DLGNativeTabBarDelegate alloc] init];
            delegate.hostBar = bar;
            nativeBar.delegate = delegate;

            UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc]
                initWithTarget:delegate
                        action:@selector(handleNativeTabLongPress:)];
            lp.minimumPressDuration = 0.45;
            lp.numberOfTouchesRequired = 1;
            lp.cancelsTouchesInView = NO;
            lp.delegate = delegate;
            [nativeBar addGestureRecognizer:lp];

            objc_setAssociatedObject(bar, kDLGNativeTabBarKey, nativeBar, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(bar, kDLGNativeDelegateKey, delegate, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [hostContainer insertSubview:nativeBar aboveSubview:bar];
        } else {
            delegate.hostBar = bar;
            if (nativeBar.superview != hostContainer) {
                [nativeBar removeFromSuperview];
                [hostContainer insertSubview:nativeBar aboveSubview:bar];
            } else if (isOnRoot) {
                NSUInteger barIdx = [hostContainer.subviews indexOfObjectIdenticalTo:bar];
                NSUInteger nativeIdx = [hostContainer.subviews indexOfObjectIdenticalTo:nativeBar];
                if (barIdx != NSNotFound && (nativeIdx == NSNotFound || nativeIdx < barIdx)) {
                    [hostContainer insertSubview:nativeBar aboveSubview:bar];
                }
            }
            if (nativeBar.opaque) nativeBar.opaque = NO;
            if (!DLG_ColorIsClear(nativeBar.backgroundColor)) nativeBar.backgroundColor = nil;
            if (nativeBar.layer.backgroundColor != NULL) nativeBar.layer.backgroundColor = NULL;
        }

        static dispatch_once_t onceToken;
        dispatch_once(&onceToken, ^{
            dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
            dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2),
                                      NSEC_PER_SEC / 2, NSEC_PER_SEC / 10);
            dispatch_source_set_event_handler(timer, ^{ DLG_RefreshAllDouyinTabBars(); });
            dispatch_resume(timer);
        });
        if (!objc_getAssociatedObject(bar, kDLGInitSyncDoneKey)) {
            objc_setAssociatedObject(bar, kDLGInitSyncDoneKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            static const double startupDelays[3] = { 0.40, 1.20, 2.80 };
            DLG_ScheduleSync(bar, startupDelays, 3);
        }

        UIButton *plusOverlayExisting = objc_getAssociatedObject(bar, kDLGPlusOverlayKey);
        if (!isOnRoot && !createdNow && nativeBar.items.count > 0) {
            if (!nativeBar.hidden) nativeBar.hidden = YES;
            if (nativeBar.userInteractionEnabled) nativeBar.userInteractionEnabled = NO;
            if (plusOverlayExisting && !plusOverlayExisting.hidden) plusOverlayExisting.hidden = YES;
            return;
        }

        if (nativeBar.hidden != !isOnRoot) nativeBar.hidden = !isOnRoot;
        if (nativeBar.alpha < 0.99 && isOnRoot) nativeBar.alpha = 1.0;
        if (nativeBar.userInteractionEnabled != isOnRoot) nativeBar.userInteractionEnabled = isOnRoot;

        if (!CGRectEqualToRect(nativeBar.frame, targetFrame)) {
            nativeBar.frame = targetFrame;
        }
        DLG_ApplyThemeToNativeTabBar(bar, nativeBar, -1.0);

        NSArray<UIView *> *buttons = DLG_OrderedTabButtons(bar);
        if (buttons.count == 0) return;

        UIImageView *plusImgView = nil;
        DLG_EnsurePlusOverlay(bar, delegate, &plusImgView);

        UIColor *badgeRed = [UIColor colorWithRed:254.0/255.0 green:44.0/255.0 blue:85.0/255.0 alpha:1.0];
        NSInteger syncedBtnIdx = DLG_MappedButtonIndexForTBC(tbc, buttons);

        BOOL isLightNow = DLG_ResolveIsLightMode(bar, -1.0);
        NSNumber *savedHomeHNum = objc_getAssociatedObject(bar, kDLGHomeIconHeightKey);
        CGFloat homeInkH = (savedHomeHNum && savedHomeHNum.doubleValue >= 11.0) ? (CGFloat)savedHomeHNum.doubleValue : 17.5;
        if (nativeBar.items.count != buttons.count) {
            objc_setAssociatedObject(bar, kDLGHomeIconMeasureCntKey, @0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            NSMutableArray<UITabBarItem *> *items = [NSMutableArray arrayWithCapacity:buttons.count];
            for (NSUInteger i = 0; i < buttons.count; i++) {
                UIView *btn = buttons[i];
                UITabBarItem *item = nil;
                if (DLG_IsPlusButton(btn)) {
                    BOOL extracted = NO;
                    UIImage *plusImg = DLG_ExtractPlusImage(bar, btn, &extracted);
                    if (plusImgView) plusImgView.image = plusImg;
                    UIImage *spacer = DLG_TransparentSpacerImage(plusImg.size);
                    item = [[UITabBarItem alloc] initWithTitle:nil image:spacer selectedImage:spacer];
                    objc_setAssociatedObject(item, kDLGPlusExtractedKey, @(extracted), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(item, kDLGPlusLightKey, @(isLightNow), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(item, kDLGPlusMidFadeKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(item, kDLGPlusRetryTickKey, @(NSDate.date.timeIntervalSince1970), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                } else {
                    NSString *title = DLG_BestLabelText(btn) ?: @"";
                    item = [[UITabBarItem alloc] initWithTitle:DLG_LocalizedTitle(title)
                                                         image:DLG_SymbolForDouyinTabTitle(title, NO, homeInkH)
                                                 selectedImage:DLG_SymbolForDouyinTabTitle(title, YES, homeInkH)];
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
            if (createdNow) {
                [nativeBar setNeedsLayout];
                [nativeBar layoutIfNeeded];
            }
            DLG_PositionPlusOverlay(bar, nativeBar, hostContainer, targetFrame, buttons, delegate, isOnRoot);
            DLG_SyncHomeIconSizeIfNeeded(bar, nativeBar, buttons);
            return;
        }

        for (NSUInteger i = 0; i < buttons.count && i < nativeBar.items.count; i++) {
            UIView *btn = buttons[i];
            UITabBarItem *item = nativeBar.items[i];
            if (DLG_IsPlusButton(btn)) {
                if (item.title.length > 0) item.title = nil;
                NSNumber *wasExtracted = objc_getAssociatedObject(item, kDLGPlusExtractedKey);
                NSNumber *wasLight = objc_getAssociatedObject(item, kDLGPlusLightKey);
                NSNumber *wasMidFade = objc_getAssociatedObject(item, kDLGPlusMidFadeKey);
                NSNumber *lastRetry = objc_getAssociatedObject(item, kDLGPlusRetryTickKey);
                NSTimeInterval now = NSDate.date.timeIntervalSince1970;
                BOOL needExtract = (!wasExtracted || !wasLight || wasLight.boolValue != isLightNow ||
                                    (wasMidFade && wasMidFade.boolValue)) ||
                                   (!wasExtracted.boolValue && (!lastRetry || now - lastRetry.doubleValue >= 0.25));
                if (needExtract) {
                    BOOL extracted = NO;
                    UIImage *plusImg = DLG_ExtractPlusImage(bar, btn, &extracted);
                    objc_setAssociatedObject(item, kDLGPlusRetryTickKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    if (extracted || !wasExtracted || (wasLight && wasLight.boolValue != isLightNow)) {
                        if (plusImgView) plusImgView.image = plusImg;
                        if (!item.image || fabs(item.image.size.width - plusImg.size.width) > 3.0 ||
                            fabs(item.image.size.height - plusImg.size.height) > 3.0) {
                            UIImage *spacer = DLG_TransparentSpacerImage(plusImg.size);
                            item.image = spacer;
                            item.selectedImage = spacer;
                        }
                        objc_setAssociatedObject(item, kDLGPlusExtractedKey, @(extracted), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        objc_setAssociatedObject(item, kDLGPlusLightKey, @(isLightNow), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        objc_setAssociatedObject(item, kDLGPlusMidFadeKey, @NO, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                }
                continue;
            }

            NSString *title = DLG_BestLabelText(btn);
            NSString *locTitle = title.length ? DLG_LocalizedTitle(title) : nil;
            if (locTitle.length > 0 && ![item.title isEqualToString:locTitle]) {
                item.title = locTitle;
                item.image = DLG_SymbolForDouyinTabTitle(title, NO, homeInkH);
                item.selectedImage = DLG_SymbolForDouyinTabTitle(title, YES, homeInkH);
            }
            if (![item.badgeColor isEqual:badgeRed]) {
                item.badgeColor = badgeRed;
            }
            NSString *badge = DLG_ReadBadgeValue(btn);
            if ((item.badgeValue != badge) && ![item.badgeValue isEqualToString:badge]) {
                item.badgeValue = badge;
            }
        }

        DLG_PositionPlusOverlay(bar, nativeBar, hostContainer, targetFrame, buttons, delegate, isOnRoot);
        DLG_SyncHomeIconSizeIfNeeded(bar, nativeBar, buttons);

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
    } @finally {
        gInAdapterLayout = NO;
    }
}

static void DLG_SyncNativeBarVisibilityOnly(UIView *bar) {
    if (gInAdapterLayout || !bar || !DLG_IsEnabled()) return;
    UITabBar *nativeBar = objc_getAssociatedObject(bar, kDLGNativeTabBarKey);
    if (!nativeBar) {
        DLG_ApplyAdapterToBar(bar);
        return;
    }
    gInAdapterLayout = YES;
    @try {
        UITabBarController *tbc = DLG_FindOwningTabBarController(bar);
        BOOL isOnRoot = DLG_IsOnRootTabScreen(bar, tbc);
        if (!gDLGAnchorVisible) {
            if (!bar.hidden) bar.hidden = YES;
            if (bar.alpha > 0.001) bar.alpha = 0.0;
            if (bar.userInteractionEnabled) bar.userInteractionEnabled = NO;
        }
        if (nativeBar.hidden != !isOnRoot) nativeBar.hidden = !isOnRoot;
        if (isOnRoot && nativeBar.alpha < 0.99) nativeBar.alpha = 1.0;
        if (nativeBar.userInteractionEnabled != isOnRoot) nativeBar.userInteractionEnabled = isOnRoot;
        UIButton *plusOverlay = objc_getAssociatedObject(bar, kDLGPlusOverlayKey);
        if (plusOverlay && plusOverlay.hidden != !isOnRoot) {
            plusOverlay.hidden = !isOnRoot;
        }
    } @finally {
        gInAdapterLayout = NO;
    }
}

static void hook_layoutSubviews(UIView *self, SEL _cmd) {
    if (gOrigLayoutSubviews) {
        gOrigLayoutSubviews(self, _cmd);
    }
    DLG_ApplyAdapterToBar(self);
}

static void hook_tbcViewDidLayoutSubviews(UIViewController *self, SEL _cmd) {
    if (gOrigTBCViewDidLayoutSubviews) {
        gOrigTBCViewDidLayoutSubviews(self, _cmd);
    }
    Class barCls = NSClassFromString(@"AWENormalModeTabBar");
    if (!barCls || !self.view) return;
    for (UIView *sub in self.view.subviews) {
        if ([sub isKindOfClass:barCls]) {
            DLG_ApplyAdapterToBar(sub);
            break;
        }
    }
}

static void DLG_HandleLightModeTransition(UIView *bar, double progress) {
    if (!DLG_IsEnabled() || gInAdapterLayout) return;
    gInAdapterLayout = YES;
    BOOL scheduleSettle = NO;
    @try {
        DLG_HideOriginalSubviews(bar);
        UITabBar *nativeBar = objc_getAssociatedObject(bar, kDLGNativeTabBarKey);
        if (nativeBar) {
            DLG_ApplyThemeToNativeTabBar(bar, nativeBar, progress);
            BOOL isLightNow = DLG_ResolveIsLightMode(bar, progress);
            BOOL isMidFade = (progress > 0.02 && progress < 0.98);
            NSArray<UIView *> *buttons = DLG_OrderedTabButtons(bar);
            UIImageView *plusImgView = objc_getAssociatedObject(bar, kDLGPlusImageViewKey);
            DLGNativeTabBarDelegate *delegate = objc_getAssociatedObject(bar, kDLGNativeDelegateKey);
            for (NSUInteger i = 0; i < buttons.count && i < nativeBar.items.count; i++) {
                UIView *btn = buttons[i];
                if (!DLG_IsPlusButton(btn)) continue;
                UITabBarItem *item = nativeBar.items[i];
                NSNumber *wasLight = objc_getAssociatedObject(item, kDLGPlusLightKey);
                NSNumber *wasExtracted = objc_getAssociatedObject(item, kDLGPlusExtractedKey);
                NSNumber *wasMidFade = objc_getAssociatedObject(item, kDLGPlusMidFadeKey);
                BOOL themeFlipped = (!wasLight || wasLight.boolValue != isLightNow);
                BOOL settledAfterMid = (wasMidFade && wasMidFade.boolValue && !isMidFade);
                if (!wasExtracted || !wasExtracted.boolValue || themeFlipped || settledAfterMid) {
                    BOOL extracted = NO;
                    UIImage *plusImg = DLG_ExtractPlusImage(bar, btn, &extracted);
                    if (extracted || !wasExtracted || themeFlipped) {
                        if (plusImgView) plusImgView.image = plusImg;
                        objc_setAssociatedObject(item, kDLGPlusExtractedKey, @(extracted), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        objc_setAssociatedObject(item, kDLGPlusLightKey, @(isLightNow), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        objc_setAssociatedObject(item, kDLGPlusMidFadeKey, @(isMidFade), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        UITabBarController *tbc = DLG_FindOwningTabBarController(bar);
                        DLG_PositionPlusOverlay(bar, nativeBar, bar.superview, nativeBar.frame, buttons, delegate,
                                                DLG_IsOnRootTabScreen(bar, tbc));
                    }
                    if (themeFlipped) {
                        scheduleSettle = YES;
                    }
                }
                break;
            }
        }
    } @finally {
        gInAdapterLayout = NO;
    }
    if (scheduleSettle) {
        static const double settleDelays[1] = { 0.15 };
        DLG_ScheduleSync(bar, settleDelays, 1);
    }
}

static void hook_switchToLightModeDouble(UIView *self, SEL _cmd, double progress, id businessID) {
    if (gOrigSwitchLightModeDouble) {
        gOrigSwitchLightModeDouble(self, _cmd, progress, businessID);
    }
    DLG_HandleLightModeTransition(self, progress);
}

static void hook_switchToLightModeFloat(UIView *self, SEL _cmd, float progress, id businessID) {
    if (gOrigSwitchLightModeFloat) {
        gOrigSwitchLightModeFloat(self, _cmd, progress, businessID);
    }
    DLG_HandleLightModeTransition(self, (double)progress);
}

static BOOL DLG_ShouldExtendFeedFrame(CGRect frame, UIView *superview) {
    if (!DLG_IsEnabled() || !superview || DLG_HasNonIdentityTransform(superview)) return NO;
    CGFloat sh = superview.bounds.size.height;
    CGFloat sw = superview.bounds.size.width;
    if (sh < 700.0 || sw < 300.0) return NO;
    if (fabs(frame.origin.y) > 1.0) return NO;
    if (fabs(frame.size.width - sw) > 2.0) return NO;
    CGFloat diff = sh - frame.size.height;
    return (diff >= 45.0 && diff <= 105.0);
}

static BOOL DLG_IsViewLockedForSize(UIView *view, const void *key, CGSize sz) {
    if (!view || !key) return NO;
    NSValue *lockedVal = objc_getAssociatedObject(view, key);
    if (!lockedVal) return NO;
    CGSize lockedSz = [lockedVal CGSizeValue];
    return (fabs(lockedSz.width - sz.width) <= 1.0 && fabs(lockedSz.height - sz.height) <= 1.0);
}

static void hook_feedSetFrame(UIView *self, SEL _cmd, CGRect frame) {
    CGRect target = frame;
    UIView *sup = self.superview;
    if (!DLG_HasNonIdentityTransform(self) &&
        !DLG_IsResponderVCInTransition(self) &&
        (!sup || !DLG_IsViewLockedForSize(sup, kDLGFeedTVCLockedSizeKey, sup.bounds.size)) &&
        DLG_ShouldExtendFeedFrame(target, sup)) {
        CGFloat diff = sup.bounds.size.height - target.size.height;
        objc_setAssociatedObject(self, kDLGFeedExtendedDeltaKey, @(diff), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        target.size.height = sup.bounds.size.height;
    }
    if (gOrigFeedSetFrame) {
        gOrigFeedSetFrame(self, _cmd, target);
    }
}

static void DLG_ExtendFeedCellSubtree(UIView *view, CGFloat sw, CGFloat targetH, NSUInteger depth) {
    if (!view || depth > 5) return;
    for (UIView *sub in view.subviews) {
        if (!CGAffineTransformIsIdentity(sub.transform)) {
            continue;
        }
        if (DLG_ShouldSkipFeedOverlaySubtree(sub)) {
            continue;
        }
        CGRect f = sub.frame;
        if (fabs(f.origin.y) <= 1.0 && fabs(f.size.width - sw) <= 2.0) {
            CGFloat diff = targetH - f.size.height;
            if (diff >= 45.0 && diff <= 105.0) {
                f.size.height = targetH;
                sub.frame = f;
            }
        }
        DLG_ExtendFeedCellSubtree(sub, sw, targetH, depth + 1);
    }
}

static void DLG_ExtendFeedCellIfNeeded(UITableViewCell *cell, CGFloat targetH) {
    if (!cell || targetH < 700.0 || DLG_HasNonIdentityTransform(cell)) return;
    CGFloat sw = cell.bounds.size.width;
    if (sw < 300.0) return;

    CGRect cf = cell.frame;
    if (fabs(cf.size.width - sw) > 2.0) return;
    CGFloat diff = targetH - cf.size.height;
    if (diff >= 45.0 && diff <= 105.0) {
        cf.size.height = targetH;
        cell.frame = cf;
    }
    if (CGAffineTransformIsIdentity(cell.contentView.transform)) {
        CGRect cbf = cell.contentView.frame;
        if (fabs(cbf.origin.y) <= 1.0 && fabs(cbf.size.width - sw) <= 2.0 &&
            (targetH - cbf.size.height) >= 45.0 && (targetH - cbf.size.height) <= 105.0) {
            cbf.size.height = targetH;
            cell.contentView.frame = cbf;
        }
        DLG_ExtendFeedCellSubtree(cell.contentView, sw, targetH, 0);
    }
}

static void hook_feedTVCViewDidLayout(UIViewController *self, SEL _cmd) {
    if (gInFeedTVCLayout) {
        if (gOrigFeedTVCViewDidLayout) {
            gOrigFeedTVCViewDidLayout(self, _cmd);
        }
        return;
    }
    gInFeedTVCLayout = YES;
    @try {
        if (gOrigFeedTVCViewDidLayout) {
            gOrigFeedTVCViewDidLayout(self, _cmd);
        }
        if (!DLG_IsEnabled() || !self.view || DLG_IsVCInTransition(self) ||
            DLG_HasNonIdentityTransform(self.view)) {
            return;
        }
        CGSize viewSize = self.view.bounds.size;
        if (viewSize.height < 700.0 || viewSize.width < 300.0) return;

        if (DLG_IsViewLockedForSize(self.view, kDLGFeedTVCLockedSizeKey, viewSize)) {
            return;
        }
        if (objc_getAssociatedObject(self.view, kDLGFeedTVCLockedSizeKey)) {
            objc_setAssociatedObject(self.view, kDLGFeedTVCLockedSizeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(self.view, kDLGFeedTVCAdjustBurstKey, @0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }

        Class feedCls = NSClassFromString(@"AWEFeedTableView");
        if (!feedCls) return;
        for (UIView *sub in self.view.subviews) {
            if (![sub isKindOfClass:feedCls] || DLG_HasNonIdentityTransform(sub)) continue;
            BOOL frameNeedsExtend = DLG_ShouldExtendFeedFrame(sub.frame, self.view);
            UITableView *tv = (UITableView *)sub;
            CGFloat checkH = frameNeedsExtend ? viewSize.height : tv.bounds.size.height;
            BOOL rowNeedsAdjust = (checkH >= 700.0 && tv.rowHeight > 0.0 &&
                                   (checkH - tv.rowHeight) >= 45.0 && (checkH - tv.rowHeight) <= 105.0);
            if (frameNeedsExtend || rowNeedsAdjust) {
                NSTimeInterval now = NSDate.date.timeIntervalSince1970;
                NSNumber *lastTick = objc_getAssociatedObject(self.view, kDLGFeedTVCAdjustTickKey);
                NSNumber *burst = objc_getAssociatedObject(self.view, kDLGFeedTVCAdjustBurstKey);
                NSInteger cnt = (lastTick && now - lastTick.doubleValue < 0.8) ? ([burst integerValue] + 1) : 1;
                objc_setAssociatedObject(self.view, kDLGFeedTVCAdjustTickKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(self.view, kDLGFeedTVCAdjustBurstKey, @(cnt), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (cnt > 6) {
                    objc_setAssociatedObject(self.view, kDLGFeedTVCLockedSizeKey,
                                             [NSValue valueWithCGSize:viewSize],
                                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    return;
                }
            }
            if (frameNeedsExtend) {
                CGRect f = sub.frame;
                CGFloat diff = viewSize.height - f.size.height;
                objc_setAssociatedObject(sub, kDLGFeedExtendedDeltaKey, @(diff), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                f.size.height = viewSize.height;
                sub.frame = f;
            }
            CGFloat th = tv.bounds.size.height;
            if (th < 700.0) continue;
            if (tv.separatorStyle != UITableViewCellSeparatorStyleNone) {
                tv.separatorStyle = UITableViewCellSeparatorStyleNone;
            }
            if (tv.rowHeight > 0.0 && (th - tv.rowHeight) >= 45.0 && (th - tv.rowHeight) <= 105.0) {
                tv.rowHeight = th;
            }
            for (UITableViewCell *cell in tv.visibleCells) {
                DLG_ExtendFeedCellIfNeeded(cell, th);
            }
        }
    } @finally {
        gInFeedTVCLayout = NO;
    }
}

static void hook_feedWillDisplayCell(id self, SEL _cmd, UITableView *tableView, UITableViewCell *cell, NSIndexPath *indexPath) {
    Class feedCls = NSClassFromString(@"AWEFeedTableView");
    BOOL canAdjust = (DLG_IsEnabled() && feedCls && tableView && cell &&
                      [tableView isKindOfClass:feedCls] &&
                      !DLG_IsResponderVCInTransition(tableView) &&
                      !DLG_HasNonIdentityTransform(tableView) &&
                      !DLG_HasNonIdentityTransform(cell));
    if (canAdjust) {
        if (tableView.separatorStyle != UITableViewCellSeparatorStyleNone) {
            tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
        }
        CGFloat th = tableView.bounds.size.height;
        if (th >= 700.0) {
            DLG_ExtendFeedCellIfNeeded(cell, th);
        }
    }
    if (gOrigFeedWillDisplayCell) {
        gOrigFeedWillDisplayCell(self, _cmd, tableView, cell, indexPath);
    }
    if (DLG_IsEnabled() && feedCls && tableView && cell &&
        [tableView isKindOfClass:feedCls] &&
        !DLG_IsResponderVCInTransition(tableView) &&
        !DLG_HasNonIdentityTransform(tableView) &&
        !DLG_HasNonIdentityTransform(cell) &&
        tableView.bounds.size.height >= 700.0) {
        DLG_ExtendFeedCellIfNeeded(cell, tableView.bounds.size.height);
    }
}

static CGFloat hook_feedHeightForRow(id self, SEL _cmd, UITableView *tableView, NSIndexPath *indexPath) {
    CGFloat h = gOrigFeedHeightForRow ? gOrigFeedHeightForRow(self, _cmd, tableView, indexPath) : 0.0;
    if (!DLG_IsEnabled() || !tableView || DLG_IsResponderVCInTransition(tableView) ||
        DLG_HasNonIdentityTransform(tableView)) {
        return h;
    }
    Class feedCls = NSClassFromString(@"AWEFeedTableView");
    if (feedCls && [tableView isKindOfClass:feedCls]) {
        CGFloat th = tableView.bounds.size.height;
        CGFloat diff = th - h;
        if (th >= 700.0 && diff >= 45.0 && diff <= 105.0) {
            objc_setAssociatedObject(tableView, kDLGFeedExtendedDeltaKey, @(diff), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            return th;
        }
    }
    return h;
}

static CGFloat DLG_AncestorExtendedFeedDelta(UIView *view) {
    Class feedCls = NSClassFromString(@"AWEFeedTableView");
    if (!feedCls) return 0.0;
    UIView *cur = view.superview;
    NSUInteger steps = 0;
    while (cur && steps < 16) {
        if ([cur isKindOfClass:feedCls]) {
            NSNumber *delta = objc_getAssociatedObject(cur, kDLGFeedExtendedDeltaKey);
            return delta ? [delta doubleValue] : 0.0;
        }
        cur = cur.superview;
        steps++;
    }
    return 0.0;
}

static void DLG_CleanProgressContainerView(UIView *v) {
    if (!v) return;
    v.layer.shadowOpacity = 0.0f;
    v.layer.borderWidth = 0.0f;
    Class sliderCls = NSClassFromString(@"AWEFeedProgressSlider");
    NSMutableArray<NSArray *> *pq = [NSMutableArray array];
    for (UIView *sub in v.subviews) {
        [pq addObject:@[sub, @NO]];
    }
    NSUInteger pVisited = 0;
    while (pq.count > 0 && pVisited < 60) {
        NSArray *pair = pq.firstObject;
        [pq removeObjectAtIndex:0];
        UIView *sub = pair[0];
        BOOL parentInSlider = [pair[1] boolValue];
        pVisited++;

        NSString *cls = NSStringFromClass([sub class]);
        BOOL isSlider = (sliderCls && [sub isKindOfClass:sliderCls]) || [cls containsString:@"Slider"];
        BOOL insideSlider = parentInSlider || isSlider;

        if (insideSlider) {
            // Keep AWEFeedProgressSlider visible and draggable (never hide or set alpha 0.0),
            // and preserve bright/white progress fill while clearing only dark track backgrounds.
            if (sub.bounds.size.height <= 8.0 && sub.bounds.size.width > 100.0) {
                if (DLG_ColorIsDark(sub.backgroundColor)) {
                    sub.backgroundColor = [UIColor clearColor];
                }
                if (DLG_IsDarkCGColor(sub.layer.backgroundColor)) {
                    sub.layer.backgroundColor = NULL;
                }
                sub.layer.shadowOpacity = 0.0f;
                sub.layer.borderWidth = 0.0f;
            }
        } else {
            if (sub.bounds.size.height <= 8.0 && sub.bounds.size.width > 100.0) {
                BOOL hadDark = DLG_ColorIsDark(sub.backgroundColor) || DLG_IsDarkCGColor(sub.layer.backgroundColor);
                if (!DLG_ColorIsClear(sub.backgroundColor)) {
                    sub.backgroundColor = [UIColor clearColor];
                }
                if (sub.layer.backgroundColor != NULL) {
                    sub.layer.backgroundColor = NULL;
                }
                sub.layer.shadowOpacity = 0.0f;
                sub.layer.borderWidth = 0.0f;
                for (CALayer *sl in sub.layer.sublayers) {
                    if ([sl isKindOfClass:[CAGradientLayer class]]) {
                        ((CAGradientLayer *)sl).colors = @[];
                    } else if (sl.bounds.size.width > 100.0 && sl.bounds.size.height <= 8.0 &&
                               DLG_IsDarkCGColor(sl.backgroundColor)) {
                        sl.backgroundColor = NULL;
                        sl.shadowOpacity = 0.0f;
                        sl.borderWidth = 0.0f;
                    }
                }
                BOOL isStaticLeafTrack = (sub.subviews.count == 0 &&
                                          ![sub isKindOfClass:[UIControl class]] &&
                                          sub.gestureRecognizers.count == 0 &&
                                          ![cls containsString:@"Thumb"] &&
                                          ![cls containsString:@"Fill"]);
                if (isStaticLeafTrack && (hadDark || sub.layer.opacity > 0.02f)) {
                    // Render static bottom hairline invisible even if host re-assigns #1A1B20 after layout,
                    // without breaking hitTest on sibling AWEFeedProgressSlider.
                    sub.layer.opacity = 0.015f;
                }
            }
        }
        for (UIView *child in sub.subviews) {
            [pq addObject:@[child, @(insideSlider)]];
        }
    }
}

static void DLG_ScheduleProgressContainerClean(UIView *v) {
    if (!v || !DLG_IsEnabled()) return;
    DLG_CleanProgressContainerView(v);
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSNumber *last = objc_getAssociatedObject(v, kDLGProgressCleanSchedKey);
    if (last && now - last.doubleValue < 0.25) return;
    objc_setAssociatedObject(v, kDLGProgressCleanSchedKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakV = v;
    static const double delays[2] = { 0.06, 0.25 };
    for (int i = 0; i < 2; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            UIView *target = weakV;
            if (target && DLG_IsEnabled()) {
                DLG_CleanProgressContainerView(target);
            }
        });
    }
}

static void hook_progressContainerLayoutSubviews(UIView *self, SEL _cmd) {
    if (gOrigProgressContainerLayout) {
        gOrigProgressContainerLayout(self, _cmd);
    }
    if (DLG_IsEnabled()) {
        DLG_ScheduleProgressContainerClean(self);
    }
}

static void hook_progressContainerDidMoveToWindow(UIView *self, SEL _cmd) {
    if (gOrigProgressContainerDidMoveToWindow) {
        gOrigProgressContainerDidMoveToWindow(self, _cmd);
    }
    if (DLG_IsEnabled() && self.window) {
        DLG_ScheduleProgressContainerClean(self);
    }
}

static void hook_progressContainerSetHidden(UIView *self, SEL _cmd, BOOL hidden) {
    if (gOrigProgressContainerSetHidden) {
        gOrigProgressContainerSetHidden(self, _cmd, hidden);
    }
    if (!hidden && DLG_IsEnabled()) {
        DLG_ScheduleProgressContainerClean(self);
    }
}

static void hook_progressContainerSetAlpha(UIView *self, SEL _cmd, CGFloat alpha) {
    if (gOrigProgressContainerSetAlpha) {
        gOrigProgressContainerSetAlpha(self, _cmd, alpha);
    }
    if (alpha > 0.05 && DLG_IsEnabled()) {
        DLG_ScheduleProgressContainerClean(self);
    }
}

static void hook_sliderLayoutSubviews(UIView *self, SEL _cmd) {
    if (gOrigSliderLayout) {
        gOrigSliderLayout(self, _cmd);
    }
    if (!DLG_IsEnabled()) return;
    Class progCls = NSClassFromString(@"AWEDPlayerProgressContainerView");
    UIView *cur = self.superview;
    NSUInteger steps = 0;
    while (cur && steps < 4) {
        if (progCls && [cur isKindOfClass:progCls]) {
            DLG_CleanProgressContainerView(cur);
            return;
        }
        cur = cur.superview;
        steps++;
    }
}

static void DLG_SoftenProgressTrackInView(UIView *root) {
    if (!root) return;
    Class progCls = NSClassFromString(@"AWEDPlayerProgressContainerView");
    if (!progCls) return;

    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSNumber *last = objc_getAssociatedObject(root, kDLGProgressCleanSchedKey);
    if (last && now - last.doubleValue < 0.2) return;
    objc_setAssociatedObject(root, kDLGProgressCleanSchedKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    NSMutableArray<UIView *> *q = [NSMutableArray arrayWithObject:root];
    NSUInteger visited = 0;
    while (q.count > 0 && visited < 240) {
        UIView *v = q.firstObject;
        [q removeObjectAtIndex:0];
        visited++;
        if ([v isKindOfClass:progCls]) {
            DLG_CleanProgressContainerView(v);
            continue;
        }
        [q addObjectsFromArray:v.subviews];
    }
}

static void DLG_RunOverlayLayoutHook(UIViewController *vc, SEL _cmd, void (*orig)(UIViewController *, SEL), BOOL softenProgress) {
    if (DLG_IsEnabled() && !gInInteractionLayout && !DLG_IsVCInTransition(vc) &&
        vc.additionalSafeAreaInsets.bottom > 0.5) {
        UIEdgeInsets cur = vc.additionalSafeAreaInsets;
        cur.bottom = 0.0;
        vc.additionalSafeAreaInsets = cur;
    }

    BOOL shouldManage = (DLG_IsEnabled() && !gInInteractionLayout && vc.view && vc.view.superview &&
                         !DLG_IsVCInTransition(vc) && !DLG_HasNonIdentityTransform(vc.view));
    CGFloat targetH = 0.0;
    if (shouldManage) {
        CGFloat delta = DLG_AncestorExtendedFeedDelta(vc.view);
        CGFloat sh = vc.view.superview.bounds.size.height;
        CGFloat sw = vc.view.superview.bounds.size.width;
        if (delta >= 45.0 && delta <= 105.0 && sh >= 700.0 && sw >= 300.0) {
            targetH = sh - delta;
            CGRect f = vc.view.frame;
            if (fabs(f.origin.y) <= 1.0 && fabs(f.size.width - sw) <= 2.0 && f.size.height > targetH + 1.0) {
                NSTimeInterval now = NSDate.date.timeIntervalSince1970;
                NSNumber *lastTick = objc_getAssociatedObject(vc.view, kDLGLastAdjustTickKey);
                NSNumber *burst = objc_getAssociatedObject(vc.view, kDLGAdjustBurstCountKey);
                NSInteger cnt = (lastTick && now - lastTick.doubleValue < 0.25) ? ([burst integerValue] + 1) : 1;
                objc_setAssociatedObject(vc.view, kDLGLastAdjustTickKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(vc.view, kDLGAdjustBurstCountKey, @(cnt), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                if (cnt <= 8) {
                    f.size.height = targetH;
                    vc.view.frame = f;
                }
            }
        }
    }

    if (orig) {
        gInInteractionLayout = YES;
        @try {
            orig(vc, _cmd);
        } @finally {
            gInInteractionLayout = NO;
        }
    }

    if (shouldManage && targetH > 0.0 && !DLG_IsVCInTransition(vc) &&
        !DLG_HasNonIdentityTransform(vc.view) && vc.view.superview) {
        CGFloat sw = vc.view.superview.bounds.size.width;
        CGRect f = vc.view.frame;
        if (fabs(f.origin.y) <= 1.0 && fabs(f.size.width - sw) <= 2.0 && f.size.height > targetH + 1.0) {
            NSNumber *burst = objc_getAssociatedObject(vc.view, kDLGAdjustBurstCountKey);
            if (!burst || [burst integerValue] <= 8) {
                f.size.height = targetH;
                vc.view.frame = f;
            }
        }
    }

    if (softenProgress && DLG_IsEnabled() && vc.view.superview) {
        DLG_SoftenProgressTrackInView(vc.view.superview);
    }
}

static void hook_interactionViewDidLayout(UIViewController *self, SEL _cmd) {
    DLG_RunOverlayLayoutHook(self, _cmd, gOrigInteractionViewDidLayout, YES);
}

static void hook_dcFeedViewDidLayout(UIViewController *self, SEL _cmd) {
    if (gInDCFeedLayout) {
        if (gOrigDCFeedViewDidLayout) {
            gOrigDCFeedViewDidLayout(self, _cmd);
        }
        return;
    }
    gInDCFeedLayout = YES;
    @try {
        if (gOrigDCFeedViewDidLayout) {
            gOrigDCFeedViewDidLayout(self, _cmd);
        }
        if (!DLG_IsEnabled() || !self.view || !self.view.window ||
            DLG_IsVCInTransition(self) || DLG_HasNonIdentityTransform(self.view)) {
            return;
        }
        CGSize viewSize = self.view.bounds.size;
        CGFloat sh = viewSize.height;
        CGFloat sw = viewSize.width;
        if (sh < 700.0 || sw < 300.0) return;

        for (UIView *sub in self.view.subviews) {
            if (![sub isKindOfClass:[UICollectionView class]] || DLG_HasNonIdentityTransform(sub)) {
                continue;
            }
            UICollectionView *cv = (UICollectionView *)sub;
            NSValue *lockedSizeVal = objc_getAssociatedObject(cv, kDLGDCLockedSizeKey);
            if (lockedSizeVal) {
                CGSize lockedSz = [lockedSizeVal CGSizeValue];
                if (fabs(lockedSz.width - sw) <= 1.0 && fabs(lockedSz.height - sh) <= 1.0) {
                    continue;
                }
                objc_setAssociatedObject(cv, kDLGDCLockedSizeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(cv, kDLGDCAdjustBurstKey, @0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(cv, kDLGDCLastTargetHKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(cv, kDLGDCOrigInsetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }

            CGRect f = cv.frame;
            if (fabs(f.size.width - sw) > 2.0) continue;
            CGFloat endY = f.origin.y + f.size.height;
            CGFloat diff = sh - endY;
            if (diff >= 45.0 && diff <= 105.0) {
                CGFloat targetH = sh - f.origin.y;
                NSTimeInterval now = NSDate.date.timeIntervalSince1970;
                NSNumber *lastTick = objc_getAssociatedObject(cv, kDLGDCAdjustTickKey);
                NSNumber *burst = objc_getAssociatedObject(cv, kDLGDCAdjustBurstKey);
                NSNumber *prevTargetH = objc_getAssociatedObject(cv, kDLGDCLastTargetHKey);

                NSInteger cnt = 1;
                if (lastTick && (now - lastTick.doubleValue) < 1.5 &&
                    prevTargetH && fabs(prevTargetH.doubleValue - targetH) <= 2.0) {
                    cnt = [burst integerValue] + 1;
                }
                objc_setAssociatedObject(cv, kDLGDCAdjustTickKey, @(now), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(cv, kDLGDCAdjustBurstKey, @(cnt), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                objc_setAssociatedObject(cv, kDLGDCLastTargetHKey, @(targetH), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

                if (cnt > 2) {
                    objc_setAssociatedObject(cv, kDLGDCLockedSizeKey,
                                             [NSValue valueWithCGSize:viewSize],
                                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    NSNumber *origInsetNum = objc_getAssociatedObject(cv, kDLGDCOrigInsetKey);
                    if (origInsetNum) {
                        UIEdgeInsets curInset = cv.contentInset;
                        CGFloat origBottom = (CGFloat)origInsetNum.doubleValue;
                        if (fabs(curInset.bottom - origBottom) > 0.5) {
                            curInset.bottom = origBottom;
                            cv.contentInset = curInset;
                        }
                    }
                    continue;
                }

                f.size.height = targetH;
                cv.frame = f;
                UIEdgeInsets inset = cv.contentInset;
                if (inset.bottom < diff - 0.5) {
                    if (!objc_getAssociatedObject(cv, kDLGDCOrigInsetKey)) {
                        objc_setAssociatedObject(cv, kDLGDCOrigInsetKey, @(inset.bottom), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                    inset.bottom = diff;
                    cv.contentInset = inset;
                }
            }
        }
    } @finally {
        gInDCFeedLayout = NO;
    }
}

static const NSInteger DLGLiveBottomGradientTag = 2026045;

@interface DLGLiveBottomGradientView : UIView
@end

@implementation DLGLiveBottomGradientView
+ (Class)layerClass {
    return [CAGradientLayer class];
}
@end

static void DLG_EnsureLiveBottomGradientOverlay(UIView *root, CGFloat sh, CGFloat sw, BOOL visible) {
    if (!root) return;
    DLGLiveBottomGradientView *grad = (DLGLiveBottomGradientView *)[root viewWithTag:DLGLiveBottomGradientTag];
    if (!visible) {
        if (grad && !grad.hidden) grad.hidden = YES;
        return;
    }
    CGFloat gh = 165.0;
    CGRect target = CGRectMake(0.0, MAX(0.0, sh - gh), sw, gh);
    if (!grad) {
        grad = [[DLGLiveBottomGradientView alloc] initWithFrame:target];
        grad.tag = DLGLiveBottomGradientTag;
        grad.userInteractionEnabled = NO;
        grad.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
        CAGradientLayer *gl = (CAGradientLayer *)grad.layer;
        gl.colors = @[
            (id)[UIColor clearColor].CGColor,
            (id)[[UIColor blackColor] colorWithAlphaComponent:0.24].CGColor,
            (id)[[UIColor blackColor] colorWithAlphaComponent:0.50].CGColor
        ];
        gl.locations = @[@0.0, @0.45, @1.0];
        gl.startPoint = CGPointMake(0.5, 0.0);
        gl.endPoint = CGPointMake(0.5, 1.0);
        NSUInteger insertIdx = 0;
        for (NSUInteger i = 0; i < root.subviews.count; i++) {
            UIView *sub = root.subviews[i];
            NSString *cls = NSStringFromClass([sub class]);
            if ([cls containsString:@"StreamView"] || [cls containsString:@"Player"]) {
                insertIdx = i + 1;
            }
        }
        [root insertSubview:grad atIndex:MIN(insertIdx, root.subviews.count)];
    } else if (!CGRectEqualToRect(grad.frame, target)) {
        grad.frame = target;
    }
    if (grad.hidden) grad.hidden = NO;
}

static BOOL DLG_SubtreeContainsString(UIView *view, NSString *needle, NSUInteger depth) {
    if (!view || depth > 4 || view.hidden || view.alpha <= 0.01) return NO;
    if ([view isKindOfClass:[UILabel class]]) {
        NSString *t = ((UILabel *)view).text ?: ((UILabel *)view).attributedText.string;
        if (t.length > 0 && [t containsString:needle]) return YES;
    } else if ([view isKindOfClass:[UIButton class]]) {
        NSString *t = ((UIButton *)view).currentTitle;
        if (t.length > 0 && [t containsString:needle]) return YES;
    }
    for (UIView *sub in view.subviews) {
        if (DLG_SubtreeContainsString(sub, needle, depth + 1)) return YES;
    }
    return NO;
}

static BOOL DLG_HasShiftedDescendant(UIView *view, NSUInteger depth) {
    if (!view || depth > 10) return NO;
    for (UIView *sub in view.subviews) {
        if ([objc_getAssociatedObject(sub, kDLGLiveShiftedKey) boolValue]) return YES;
        if (DLG_HasShiftedDescendant(sub, depth + 1)) return YES;
    }
    return NO;
}

static void DLG_ShiftBottomSubtree(UIView *view, UIView *root, CGFloat sh, CGFloat sw, CGFloat delta, NSUInteger depth, BOOL *foundFullBottomGradient) {
    if (!view || depth > 20 || view.hidden || view.alpha <= 0.01) return;
    if (view.tag == DLGLiveBottomGradientTag) return;

    if (view != root) {
        NSString *cls = NSStringFromClass([view class]);
        CGRect f = [view convertRect:view.bounds toView:root];
        CGFloat endY = f.origin.y + f.size.height;

        BOOL isGradientLike = ([cls rangeOfString:@"Gradient" options:NSCaseInsensitiveSearch].location != NSNotFound) ||
                              [view.layer isKindOfClass:[CAGradientLayer class]];
        if (isGradientLike && f.size.width >= sw * 0.85 && f.origin.y >= sh * 0.45 && f.size.height < sh * 0.55) {
            if (!CGAffineTransformIsIdentity(view.transform)) {
                view.transform = CGAffineTransformIdentity;
            }
            if (endY >= sh - delta - 24.0 && endY < sh - 2.0 && view.superview) {
                CGRect vf = view.frame;
                vf.size.height += (sh - endY);
                view.frame = vf;
                for (CALayer *sl in view.layer.sublayers) {
                    if ([sl isKindOfClass:[CAGradientLayer class]]) {
                        sl.frame = view.bounds;
                    }
                }
                endY = sh;
            }
            if (endY >= sh - 4.0 && foundFullBottomGradient) {
                *foundFullBottomGradient = YES;
            }
            return;
        }

        if ([objc_getAssociatedObject(view, kDLGLiveShiftedKey) boolValue]) {
            if (CGAffineTransformIsIdentity(view.transform)) {
                view.transform = CGAffineTransformMakeTranslation(0.0, -delta);
            }
            return;
        }

        BOOL isEnterRoomPill = (f.origin.y >= sh * 0.42 && f.size.height >= 16.0 && f.size.height <= 140.0 &&
                                f.size.width <= sw * 0.88 && DLG_SubtreeContainsString(view, @"进入直播间", 0));
        BOOL isBottomAnchored = (!isGradientLike || f.size.width < sw * 0.85) &&
                                (f.origin.y >= sh * 0.50 && f.size.height < sh * 0.42 &&
                                 (endY >= sh - 260.0 || isEnterRoomPill));
        if (isBottomAnchored && !DLG_HasShiftedDescendant(view, 0)) {
            if (CGAffineTransformIsIdentity(view.transform)) {
                view.transform = CGAffineTransformMakeTranslation(0.0, -delta);
                objc_setAssociatedObject(view, kDLGLiveShiftedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            }
            return;
        }
    }
    for (UIView *sub in view.subviews) {
        DLG_ShiftBottomSubtree(sub, root, sh, sw, delta, depth + 1, foundFullBottomGradient);
    }
}

static void DLG_ResetTransformSubtree(UIView *view, NSUInteger depth) {
    if (!view || depth > 20) return;
    if (view.tag == DLGLiveBottomGradientTag) {
        view.hidden = YES;
        return;
    }
    if ([objc_getAssociatedObject(view, kDLGLiveShiftedKey) boolValue]) {
        objc_setAssociatedObject(view, kDLGLiveShiftedKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (!CGAffineTransformIsIdentity(view.transform)) {
        view.transform = CGAffineTransformIdentity;
    }
    for (UIView *sub in view.subviews) {
        DLG_ResetTransformSubtree(sub, depth + 1);
    }
}

static void DLG_ApplyLivePreStreamShift(UIViewController *vc) {
    if (gInLiveShift || !vc || !vc.view) return;
    gInLiveShift = YES;
    @try {
        if (!DLG_IsEnabled()) {
            DLG_ResetTransformSubtree(vc.view, 0);
            return;
        }
        if (DLG_IsVCInTransition(vc) || DLG_HasNonIdentityTransform(vc.view)) {
            return;
        }
        CGFloat delta = DLG_AncestorExtendedFeedDelta(vc.view);
        if (delta < 45.0 || delta > 105.0) delta = 83.0;
        CGFloat sh = vc.view.bounds.size.height;
        CGFloat sw = vc.view.bounds.size.width;
        if (sh >= 700.0 && sw >= 300.0) {
            BOOL foundGrad = NO;
            DLG_ShiftBottomSubtree(vc.view, vc.view, sh, sw, delta, 0, &foundGrad);
            DLG_EnsureLiveBottomGradientOverlay(vc.view, sh, sw, !foundGrad);
        }
    } @finally {
        gInLiveShift = NO;
    }
}

static void DLG_ScheduleLivePreStreamShift(UIViewController *vc) {
    DLG_ApplyLivePreStreamShift(vc);
    __weak UIViewController *weakSelf = vc;
    static const double delays[3] = { 0.12, 0.40, 0.85 };
    for (int i = 0; i < 3; i++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delays[i] * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            DLG_ApplyLivePreStreamShift(weakSelf);
        });
    }
}

static void hook_livePreStreamViewDidLayout(UIViewController *self, SEL _cmd) {
    if (gOrigLivePreStreamViewDidLayout) {
        gOrigLivePreStreamViewDidLayout(self, _cmd);
    }
    DLG_ScheduleLivePreStreamShift(self);
}

static void hook_livePreStreamPrepareDisplay(UIViewController *self, SEL _cmd) {
    if (gOrigLivePreStreamPrepareDisplay) {
        gOrigLivePreStreamPrepareDisplay(self, _cmd);
    }
    DLG_ScheduleLivePreStreamShift(self);
}

static void hook_livePreStreamLayoutCenter(UIViewController *self, SEL _cmd) {
    if (gOrigLivePreStreamLayoutCenter) {
        gOrigLivePreStreamLayoutCenter(self, _cmd);
    }
    DLG_ApplyLivePreStreamShift(self);
}

static void hook_livePreStreamViewDidAppear(UIViewController *self, SEL _cmd, BOOL animated) {
    if (gOrigLivePreStreamViewDidAppear) {
        gOrigLivePreStreamViewDidAppear(self, _cmd, animated);
    }
    DLG_ScheduleLivePreStreamShift(self);
}

static void hook_liveSetHiddenGradient(UIViewController *self, SEL _cmd, BOOL hidden) {
    if (gOrigLiveSetHiddenGradient) {
        gOrigLiveSetHiddenGradient(self, _cmd, hidden);
    }
    if (!DLG_IsEnabled() || !self.view) return;
    if (hidden) {
        UIView *grad = [self.view viewWithTag:DLGLiveBottomGradientTag];
        if (grad && !grad.hidden) grad.hidden = YES;
    } else {
        DLG_ApplyLivePreStreamShift(self);
    }
}

static void hook_liveUpdateBottomGradient(UIViewController *self, SEL _cmd, id fromColor, id toColor, double height) {
    if (gOrigLiveUpdateBottomGradient) {
        gOrigLiveUpdateBottomGradient(self, _cmd, fromColor, toColor, height);
    }
    if (DLG_IsEnabled()) {
        DLG_ApplyLivePreStreamShift(self);
    }
}

static void hook_liveStreamViewLayout(UIView *self, SEL _cmd) {
    if (gOrigLiveStreamViewLayout) {
        gOrigLiveStreamViewLayout(self, _cmd);
    }
    if (!DLG_IsEnabled() || gInLiveShift || DLG_HasNonIdentityTransform(self)) return;
    Class livePreCls = NSClassFromString(@"AWELiveNewPreStreamViewController");
    if (!livePreCls) return;
    UIResponder *r = self.nextResponder;
    while (r) {
        if ([r isKindOfClass:livePreCls]) {
            DLG_ApplyLivePreStreamShift((UIViewController *)r);
            break;
        }
        r = r.nextResponder;
    }
}

static void hook_mallViewDidLayout(UIViewController *self, SEL _cmd) {
    if (gInMallLayout) {
        if (gOrigMallViewDidLayout) {
            gOrigMallViewDidLayout(self, _cmd);
        }
        return;
    }
    gInMallLayout = YES;
    @try {
        if (gOrigMallViewDidLayout) {
            gOrigMallViewDidLayout(self, _cmd);
        }
        if (!DLG_IsEnabled() || !self.view || DLG_IsVCInTransition(self) ||
            DLG_HasNonIdentityTransform(self.view)) {
            return;
        }
        if (self.additionalSafeAreaInsets.bottom > 0.5) {
            UIEdgeInsets cur = self.additionalSafeAreaInsets;
            cur.bottom = 0.0;
            self.additionalSafeAreaInsets = cur;
        }
        if (![self.view.backgroundColor isEqual:[UIColor whiteColor]]) {
            self.view.backgroundColor = [UIColor whiteColor];
        }
        if (self.view.layer.backgroundColor != NULL) {
            self.view.layer.backgroundColor = [UIColor whiteColor].CGColor;
        }
        CGFloat sh = self.view.bounds.size.height;
        CGFloat sw = self.view.bounds.size.width;
        if (sh >= 700.0 && sw >= 300.0) {
            for (UIView *sub in self.view.subviews) {
                if (!CGAffineTransformIsIdentity(sub.transform)) continue;
                CGRect f = sub.frame;
                if (fabs(f.origin.y) <= 1.0 && fabs(f.size.width - sw) <= 2.0) {
                    CGFloat diff = sh - f.size.height;
                    if (diff >= 45.0 && diff <= 105.0) {
                        f.size.height = sh;
                        sub.frame = f;
                    }
                }
            }
        }
    } @finally {
        gInMallLayout = NO;
    }
}

static void hook_updateTabBarButtons(UIView *self, SEL _cmd, id buttons) {
    if (gOrigUpdateTabBarButtons) {
        gOrigUpdateTabBarButtons(self, _cmd, buttons);
    }
    DLG_ApplyAdapterToBar(self);
}

static void hook_updateTabBarButtonsAnim(UIView *self, SEL _cmd, id buttons, BOOL animated) {
    if (gOrigUpdateTabBarButtonsAnim) {
        gOrigUpdateTabBarButtonsAnim(self, _cmd, buttons, animated);
    }
    DLG_ApplyAdapterToBar(self);
}

static void hook_barSetHidden(UIView *self, SEL _cmd, BOOL hidden) {
    if (gDLGAnchorVisible) { if (gOrigBarSetHidden) gOrigBarSetHidden(self, _cmd, hidden); return; }
    if (!gInAdapterLayout) {
        objc_setAssociatedObject(self, kDLGHostWantsHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL target = (!gInAdapterLayout && DLG_IsEnabled()) ? YES : hidden;
    if (gOrigBarSetHidden) {
        gOrigBarSetHidden(self, _cmd, target);
    }
    if (!gInAdapterLayout && DLG_IsEnabled()) {
        DLG_SyncNativeBarVisibilityOnly(self);
    }
}

static void hook_barSetAlpha(UIView *self, SEL _cmd, CGFloat alpha) {
    if (gDLGAnchorVisible) { if (gOrigBarSetAlpha) gOrigBarSetAlpha(self, _cmd, alpha); return; }
    if (!gInAdapterLayout) {
        objc_setAssociatedObject(self, kDLGHostWantsAlphaKey, @(alpha), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    CGFloat target = (!gInAdapterLayout && DLG_IsEnabled()) ? 0.0 : alpha;
    if (gOrigBarSetAlpha) {
        gOrigBarSetAlpha(self, _cmd, target);
    }
    if (!gInAdapterLayout && DLG_IsEnabled()) {
        DLG_SyncNativeBarVisibilityOnly(self);
    }
}

static void hook_updateBottomTabSeparatorLineHidden(UIViewController *self, SEL _cmd, BOOL hidden) {
    BOOL target = DLG_IsEnabled() ? YES : hidden;
    if (gOrigUpdateSepHidden) {
        gOrigUpdateSepHidden(self, _cmd, target);
    }
}

void DLG_InstallDouyinTabBarAdapter(void) {
    Class barCls = NSClassFromString(@"AWENormalModeTabBar");
    if (!barCls) return;

    if (!gOrigLayoutSubviews) {
        IMP origLayout = NULL;
        if (DLG_SwizzleInstanceMethod(barCls, @selector(layoutSubviews), (IMP)hook_layoutSubviews, &origLayout)) {
            gOrigLayoutSubviews = (void (*)(UIView *, SEL))origLayout;
        }
    }

    if (!gOrigBarSetHidden) {
        IMP origSetHidden = NULL;
        if (DLG_SwizzleInstanceMethod(barCls, @selector(setHidden:), (IMP)hook_barSetHidden, &origSetHidden)) {
            gOrigBarSetHidden = (void (*)(UIView *, SEL, BOOL))origSetHidden;
        }
    }

    if (!gOrigBarSetAlpha) {
        IMP origSetAlpha = NULL;
        if (DLG_SwizzleInstanceMethod(barCls, @selector(setAlpha:), (IMP)hook_barSetAlpha, &origSetAlpha)) {
            gOrigBarSetAlpha = (void (*)(UIView *, SEL, CGFloat))origSetAlpha;
        }
    }

    if (!gOrigUpdateTabBarButtons) {
        SEL updSel = NSSelectorFromString(@"updateTabBarButtons:");
        if (class_getInstanceMethod(barCls, updSel)) {
            IMP origUpd = NULL;
            if (DLG_SwizzleInstanceMethod(barCls, updSel, (IMP)hook_updateTabBarButtons, &origUpd)) {
                gOrigUpdateTabBarButtons = (void (*)(UIView *, SEL, id))origUpd;
            }
        }
    }
    if (!gOrigUpdateTabBarButtonsAnim) {
        SEL updAnimSel = NSSelectorFromString(@"updateTabBarButtons:animated:");
        if (class_getInstanceMethod(barCls, updAnimSel)) {
            IMP origUpdAnim = NULL;
            if (DLG_SwizzleInstanceMethod(barCls, updAnimSel, (IMP)hook_updateTabBarButtonsAnim, &origUpdAnim)) {
                gOrigUpdateTabBarButtonsAnim = (void (*)(UIView *, SEL, id, BOOL))origUpdAnim;
            }
        }
    }

    Class tbcCls = NSClassFromString(@"AWENormalModeTabBarController");
    if (tbcCls) {
        if (!gOrigTBCViewDidLayoutSubviews) {
            IMP origTBC = NULL;
            if (DLG_SwizzleInstanceMethod(tbcCls, @selector(viewDidLayoutSubviews), (IMP)hook_tbcViewDidLayoutSubviews, &origTBC)) {
                gOrigTBCViewDidLayoutSubviews = (void (*)(UIViewController *, SEL))origTBC;
            }
        }
        if (!gOrigUpdateSepHidden) {
            SEL sepSel = NSSelectorFromString(@"updateBottomTabSeparatorLineHidden:");
            if (class_getInstanceMethod(tbcCls, sepSel)) {
                IMP origSep = NULL;
                if (DLG_SwizzleInstanceMethod(tbcCls, sepSel, (IMP)hook_updateBottomTabSeparatorLineHidden, &origSep)) {
                    gOrigUpdateSepHidden = (void (*)(UIViewController *, SEL, BOOL))origSep;
                }
            }
        }
    }

    if (!gOrigSwitchLightModeDouble && !gOrigSwitchLightModeFloat) {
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

    Class feedTableCls = NSClassFromString(@"AWEFeedTableView");
    if (feedTableCls && !gOrigFeedSetFrame) {
        IMP orig = NULL;
        if (DLG_SwizzleInstanceMethod(feedTableCls, @selector(setFrame:), (IMP)hook_feedSetFrame, &orig)) {
            gOrigFeedSetFrame = (void (*)(UIView *, SEL, CGRect))orig;
        }
    }

    Class feedTVCCls = NSClassFromString(@"AWEFeedTableViewController");
    if (feedTVCCls) {
        if (!gOrigFeedTVCViewDidLayout) {
            IMP origLayoutTVC = NULL;
            if (DLG_SwizzleInstanceMethod(feedTVCCls, @selector(viewDidLayoutSubviews), (IMP)hook_feedTVCViewDidLayout, &origLayoutTVC)) {
                gOrigFeedTVCViewDidLayout = (void (*)(UIViewController *, SEL))origLayoutTVC;
            }
        }
        if (!gOrigFeedHeightForRow) {
            SEL hSel = @selector(tableView:heightForRowAtIndexPath:);
            if (class_getInstanceMethod(feedTVCCls, hSel)) {
                IMP origH = NULL;
                if (DLG_SwizzleInstanceMethod(feedTVCCls, hSel, (IMP)hook_feedHeightForRow, &origH)) {
                    gOrigFeedHeightForRow = (CGFloat (*)(id, SEL, UITableView *, NSIndexPath *))origH;
                }
            }
        }
        if (!gOrigFeedWillDisplayCell) {
            SEL wdSel = @selector(tableView:willDisplayCell:forRowAtIndexPath:);
            if (class_getInstanceMethod(feedTVCCls, wdSel)) {
                IMP origWD = NULL;
                if (DLG_SwizzleInstanceMethod(feedTVCCls, wdSel, (IMP)hook_feedWillDisplayCell, &origWD)) {
                    gOrigFeedWillDisplayCell = (void (*)(id, SEL, UITableView *, UITableViewCell *, NSIndexPath *))origWD;
                }
            }
        }
    }

    Class interactionCls = NSClassFromString(@"AWEPlayInteractionViewController");
    if (interactionCls && !gOrigInteractionViewDidLayout) {
        IMP origInt = NULL;
        if (DLG_SwizzleInstanceMethod(interactionCls, @selector(viewDidLayoutSubviews), (IMP)hook_interactionViewDidLayout, &origInt)) {
            gOrigInteractionViewDidLayout = (void (*)(UIViewController *, SEL))origInt;
        }
    }

    Class progCls = NSClassFromString(@"AWEDPlayerProgressContainerView");
    if (progCls) {
        if (!gOrigProgressContainerLayout) {
            IMP origProg = NULL;
            if (DLG_SwizzleInstanceMethod(progCls, @selector(layoutSubviews), (IMP)hook_progressContainerLayoutSubviews, &origProg)) {
                gOrigProgressContainerLayout = (void (*)(UIView *, SEL))origProg;
            }
        }
        if (!gOrigProgressContainerDidMoveToWindow) {
            IMP origMove = NULL;
            if (DLG_SwizzleInstanceMethod(progCls, @selector(didMoveToWindow), (IMP)hook_progressContainerDidMoveToWindow, &origMove)) {
                gOrigProgressContainerDidMoveToWindow = (void (*)(UIView *, SEL))origMove;
            }
        }
        if (!gOrigProgressContainerSetHidden) {
            IMP origHid = NULL;
            if (DLG_SwizzleInstanceMethod(progCls, @selector(setHidden:), (IMP)hook_progressContainerSetHidden, &origHid)) {
                gOrigProgressContainerSetHidden = (void (*)(UIView *, SEL, BOOL))origHid;
            }
        }
        if (!gOrigProgressContainerSetAlpha) {
            IMP origAlp = NULL;
            if (DLG_SwizzleInstanceMethod(progCls, @selector(setAlpha:), (IMP)hook_progressContainerSetAlpha, &origAlp)) {
                gOrigProgressContainerSetAlpha = (void (*)(UIView *, SEL, CGFloat))origAlp;
            }
        }
    }

    Class sliderCls = NSClassFromString(@"AWEFeedProgressSlider");
    if (sliderCls && !gOrigSliderLayout) {
        IMP origSlider = NULL;
        if (DLG_SwizzleInstanceMethod(sliderCls, @selector(layoutSubviews), (IMP)hook_sliderLayoutSubviews, &origSlider)) {
            gOrigSliderLayout = (void (*)(UIView *, SEL))origSlider;
        }
    }

    Class dcFeedCls = NSClassFromString(@"AWEDCFeedListViewController");
    if (dcFeedCls && !gOrigDCFeedViewDidLayout) {
        IMP origDC = NULL;
        if (DLG_SwizzleInstanceMethod(dcFeedCls, @selector(viewDidLayoutSubviews), (IMP)hook_dcFeedViewDidLayout, &origDC)) {
            gOrigDCFeedViewDidLayout = (void (*)(UIViewController *, SEL))origDC;
        }
    }

    Class livePreCls = NSClassFromString(@"AWELiveNewPreStreamViewController");
    if (livePreCls) {
        if (!gOrigLivePreStreamViewDidLayout) {
            IMP origLive = NULL;
            if (DLG_SwizzleInstanceMethod(livePreCls, @selector(viewDidLayoutSubviews), (IMP)hook_livePreStreamViewDidLayout, &origLive)) {
                gOrigLivePreStreamViewDidLayout = (void (*)(UIViewController *, SEL))origLive;
            }
        }
        if (!gOrigLivePreStreamPrepareDisplay) {
            SEL prepSel = NSSelectorFromString(@"prepareForElementsDisplay");
            if (class_getInstanceMethod(livePreCls, prepSel)) {
                IMP origPrep = NULL;
                if (DLG_SwizzleInstanceMethod(livePreCls, prepSel, (IMP)hook_livePreStreamPrepareDisplay, &origPrep)) {
                    gOrigLivePreStreamPrepareDisplay = (void (*)(UIViewController *, SEL))origPrep;
                }
            }
        }
        if (!gOrigLivePreStreamLayoutCenter) {
            SEL ctrSel = NSSelectorFromString(@"layoutCenterContainer");
            if (class_getInstanceMethod(livePreCls, ctrSel)) {
                IMP origCtr = NULL;
                if (DLG_SwizzleInstanceMethod(livePreCls, ctrSel, (IMP)hook_livePreStreamLayoutCenter, &origCtr)) {
                    gOrigLivePreStreamLayoutCenter = (void (*)(UIViewController *, SEL))origCtr;
                }
            }
        }
        if (!gOrigLivePreStreamViewDidAppear) {
            IMP origAppear = NULL;
            if (DLG_SwizzleInstanceMethod(livePreCls, @selector(viewDidAppear:), (IMP)hook_livePreStreamViewDidAppear, &origAppear)) {
                gOrigLivePreStreamViewDidAppear = (void (*)(UIViewController *, SEL, BOOL))origAppear;
            }
        }
        if (!gOrigLiveSetHiddenGradient) {
            SEL hidGradSel = NSSelectorFromString(@"setShouldHiddenGradientContainerView:");
            if (class_getInstanceMethod(livePreCls, hidGradSel)) {
                IMP origHG = NULL;
                if (DLG_SwizzleInstanceMethod(livePreCls, hidGradSel, (IMP)hook_liveSetHiddenGradient, &origHG)) {
                    gOrigLiveSetHiddenGradient = (void (*)(UIViewController *, SEL, BOOL))origHG;
                }
            }
        }
        if (!gOrigLiveUpdateBottomGradient) {
            SEL updGradSel = NSSelectorFromString(@"updateBottomGradientViewFromColor:toColor:height:");
            if (class_getInstanceMethod(livePreCls, updGradSel)) {
                IMP origUG = NULL;
                if (DLG_SwizzleInstanceMethod(livePreCls, updGradSel, (IMP)hook_liveUpdateBottomGradient, &origUG)) {
                    gOrigLiveUpdateBottomGradient = (void (*)(UIViewController *, SEL, id, id, double))origUG;
                }
            }
        }
    }

    Class liveStreamViewCls = NSClassFromString(@"AWELivePreStreamView");
    if (liveStreamViewCls && !gOrigLiveStreamViewLayout) {
        IMP origStream = NULL;
        if (DLG_SwizzleInstanceMethod(liveStreamViewCls, @selector(layoutSubviews), (IMP)hook_liveStreamViewLayout, &origStream)) {
            gOrigLiveStreamViewLayout = (void (*)(UIView *, SEL))origStream;
        }
    }

    Class mallCls = NSClassFromString(@"AWEECNewBottomMallViewController");
    if (mallCls && !gOrigMallViewDidLayout) {
        IMP origMall = NULL;
        if (DLG_SwizzleInstanceMethod(mallCls, @selector(viewDidLayoutSubviews), (IMP)hook_mallViewDidLayout, &origMall)) {
            gOrigMallViewDidLayout = (void (*)(UIViewController *, SEL))origMall;
        }
    }
}

static void DLG_RefreshInView(UIView *view, Class barCls) {
    if (view.tag == DLGNativeTabBarTag) return;
    if (barCls && [view isKindOfClass:barCls]) {
        DLG_ApplyAdapterToBar(view);
        return;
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
