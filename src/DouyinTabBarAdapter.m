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
static const void *kDLGPlusExtractedKey    = &kDLGPlusExtractedKey;
static const void *kDLGPlusLightKey        = &kDLGPlusLightKey;
static const void *kDLGLiveShiftedKey      = &kDLGLiveShiftedKey;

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
static void (*gOrigDCFeedViewDidLayout)(UIViewController *, SEL) = NULL;
static void (*gOrigLivePreStreamViewDidLayout)(UIViewController *, SEL) = NULL;
static void (*gOrigLivePreStreamPrepareDisplay)(UIViewController *, SEL) = NULL;
static void (*gOrigLivePreStreamLayoutCenter)(UIViewController *, SEL) = NULL;
static void (*gOrigLivePreStreamViewDidAppear)(UIViewController *, SEL, BOOL) = NULL;
static void (*gOrigLiveStreamViewLayout)(UIView *, SEL) = NULL;
static void (*gOrigMallViewDidLayout)(UIViewController *, SEL) = NULL;
static BOOL gInAdapterLayout = NO;
static BOOL gInInteractionLayout = NO;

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
    DLG_RestoreViewStates(bar);
}

static BOOL DLG_ColorIsClear(UIColor *color) {
    if (!color) return YES;
    CGFloat a = 0.0;
    if ([color getRed:NULL green:NULL blue:NULL alpha:&a]) return a <= 0.001;
    if ([color getWhite:NULL alpha:&a]) return a <= 0.001;
    return [color isEqual:[UIColor clearColor]];
}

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

// Diagnostic: last long-press dispatch, surfaced in the scout report.
static NSString *gDLGLastLongPressLog = nil;
static BOOL gDLGAnchorVisible = NO;
NSString *DLG_LastLongPressLog(void) { return gDLGLastLongPressLog ?: @"(none)"; }

// All labels inside a button with geometry, for the scout report.
static void DLG_CollectLabels(UIView *view, UIView *root, NSMutableArray<NSString *> *out) {
    if ([view isKindOfClass:[UILabel class]]) {
        UILabel *lbl = (UILabel *)view;
        NSString *t = lbl.text.length ? lbl.text : lbl.attributedText.string;
        if (t.length) {
            CGRect f = [lbl convertRect:lbl.bounds toView:root];
            [out addObject:[NSString stringWithFormat:@"%@(x=%.0f y=%.0f w=%.0f h=%.0f a=%.2f%@)",
                t, f.origin.x, f.origin.y, f.size.width, f.size.height,
                lbl.alpha, lbl.hidden ? @" HID" : @""]];
        }
    }
    for (UIView *sub in view.subviews) DLG_CollectLabels(sub, root, out);
}
// Pick the label actually shown: inside button bounds, visible, nearest centre.
// Switchable buttons (朋友/商城) carry both labels; first-in-tree can be the hidden one.
static void DLG_CollectLabelViews(UIView *view, NSMutableArray<UILabel *> *out) {
    if ([view isKindOfClass:[UILabel class]]) [out addObject:(UILabel *)view];
    for (UIView *sub in view.subviews) DLG_CollectLabelViews(sub, out);
}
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
NSString *DLG_ButtonDiagnostics(UIView *bar) {
    NSArray<UIView *> *buttons = DLG_OrderedTabButtons(bar);
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (NSUInteger i = 0; i < buttons.count; i++) {
        UIView *b = buttons[i];
        NSMutableArray<NSString *> *labels = [NSMutableArray array];
        DLG_CollectLabels(b, b, labels);
        id typeV=nil,indexV=nil,statusV=nil,contentV=nil;
        @try { typeV=[b valueForKey:@"type"]; } @catch (__unused NSException *e) {}
        @try { indexV=[b valueForKey:@"index"]; } @catch (__unused NSException *e) {}
        @try { statusV=[b valueForKey:@"status"]; } @catch (__unused NSException *e) {}
        @try { contentV=[b valueForKey:@"contentType"]; } @catch (__unused NSException *e) {}
        [lines addObject:[NSString stringWithFormat:@"btn[%lu] %@ frame=(%.0f,%.0f,%.0f,%.0f) hidden=%d a=%.2f type=%@ index=%@ status=%@ contentType=%@ labels=[%@]",
            (unsigned long)i, NSStringFromClass([b class]),
            b.frame.origin.x, b.frame.origin.y, b.frame.size.width, b.frame.size.height,
            b.hidden ? 1 : 0, b.alpha, typeV ?: @"?", indexV ?: @"?", statusV ?: @"?", contentV ?: @"?",
            [labels componentsJoinedByString:@", "]]];
    }
    return [lines componentsJoinedByString:@"\n"];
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

static BOOL DLG_CollectVisualIconRect(UIView *view, UIView *root, CGRect *outRect, NSUInteger depth) {
    if (!view || depth > 5) return NO;
    if (view != root && (view.hidden || view.alpha <= 0.05)) return NO;
    NSString *cls = NSStringFromClass([view class]);
    if ([cls containsString:@"Badge"] || [cls containsString:@"TransitionBackground"]) return NO;

    BOOL found = NO;
    if (view != root && view.bounds.size.width >= 6.0 && view.bounds.size.height >= 6.0) {
        BOOL hasVisual = ([view isKindOfClass:[UIImageView class]] && ((UIImageView *)view).image != nil) ||
                         ([view isKindOfClass:[UIButton class]] && ((UIButton *)view).currentImage != nil) ||
                         !DLG_ColorIsClear(view.backgroundColor) ||
                         view.layer.backgroundColor != NULL ||
                         view.layer.borderWidth > 0.1 ||
                         view.layer.contents != nil;
        if (hasVisual) {
            CGRect r = [view convertRect:view.bounds toView:root];
            if (r.size.width <= 64.0 && r.size.height <= 48.0 && CGRectIntersectsRect(r, root.bounds)) {
                *outRect = found ? CGRectUnion(*outRect, r) : r;
                found = YES;
            }
        }
    }
    for (UIView *sub in view.subviews) {
        CGRect subR = CGRectZero;
        if (DLG_CollectVisualIconRect(sub, root, &subR, depth + 1)) {
            *outRect = found ? CGRectUnion(*outRect, subR) : subR;
            found = YES;
        }
    }
    return found;
}

static UIImage *DLG_ExtractPlusImage(UIView *plusBtn, BOOL *outExtracted) {
    if (outExtracted) *outExtracted = NO;
    if (plusBtn && plusBtn.bounds.size.width >= 20.0 && plusBtn.bounds.size.height >= 16.0) {
        BOOL wasHidden = plusBtn.hidden;
        CGFloat wasAlpha = plusBtn.alpha;
        @try {
            if (wasHidden) plusBtn.hidden = NO;
            if (wasAlpha < 0.99) plusBtn.alpha = 1.0;
            NSMutableArray<UIView *> *aq = [NSMutableArray arrayWithArray:plusBtn.subviews];
            while (aq.count > 0) {
                UIView *av = aq.firstObject; [aq removeObjectAtIndex:0];
                if (av.alpha < 0.99) av.alpha = 1.0;
                if (av.hidden) av.hidden = NO;
                [aq addObjectsFromArray:av.subviews];
            }

            CGRect iconRect = CGRectZero;
            BOOL hasRect = DLG_CollectVisualIconRect(plusBtn, plusBtn, &iconRect, 0);
            if (hasRect && iconRect.size.width >= 14.0 && iconRect.size.height >= 12.0) {
                iconRect = CGRectIntersection(plusBtn.bounds, CGRectInset(iconRect, -1.0, -1.0));
                CGSize maxTarget = CGSizeMake(40.0, 30.0);
                CGFloat scale = MIN(1.0, MIN(maxTarget.width / iconRect.size.width, maxTarget.height / iconRect.size.height));
                CGSize outSize = CGSizeMake(ceil(iconRect.size.width * scale), ceil(iconRect.size.height * scale));
                if (outSize.width >= 14.0 && outSize.height >= 12.0) {
                    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
                    fmt.opaque = NO;
                    fmt.scale = 0.0;
                    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:outSize format:fmt];
                    UIImage *rendered = [r imageWithActions:^(UIGraphicsImageRendererContext * _Nonnull ctx) {
                        CGContextRef cg = ctx.CGContext;
                        CGContextScaleCTM(cg, scale, scale);
                        CGContextTranslateCTM(cg, -iconRect.origin.x, -iconRect.origin.y);
                        [plusBtn.layer renderInContext:cg];
                    }];
                    if (rendered && rendered.size.width >= 14.0) {
                        if (outExtracted) *outExtracted = YES;
                        return [rendered imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
                    }
                }
            }
        } @catch (NSException * __unused ex) {
        } @finally {
            plusBtn.hidden = wasHidden;
            plusBtn.alpha = wasAlpha;
        }
    }

    static UIImage *sFallbackPlusImg = nil;
    if (!sFallbackPlusImg) {
        UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:21.0
                                                                                          weight:UIImageSymbolWeightSemibold];
        sFallbackPlusImg = [UIImage systemImageNamed:@"plus.app.fill" withConfiguration:cfg];
    }
    return sFallbackPlusImg;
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


// Hand-drawn TikTok-style home icon (filled when selected, outline otherwise).
static UIImage *DLG_DrawnHomeIcon(BOOL selected) {
    CGSize size = CGSizeMake(28, 28);
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    CGContextRef ctx = UIGraphicsGetCurrentContext();
    [[UIColor blackColor] set];
    UIBezierPath *house = [UIBezierPath bezierPath];
    [house moveToPoint:CGPointMake(14, 3.5)];
    [house addQuadCurveToPoint:CGPointMake(24.5, 12.5) controlPoint:CGPointMake(19.5, 7.5)];
    [house addQuadCurveToPoint:CGPointMake(22.3, 13.2) controlPoint:CGPointMake(24.8, 13.4)];
    [house addLineToPoint:CGPointMake(22.3, 22.8)];
    [house addQuadCurveToPoint:CGPointMake(20.8, 24.3) controlPoint:CGPointMake(22.3, 24.3)];
    [house addLineToPoint:CGPointMake(17.2, 24.3)];
    [house addLineToPoint:CGPointMake(17.2, 18.2)];
    [house addQuadCurveToPoint:CGPointMake(14, 16.2) controlPoint:CGPointMake(14, 16.8)];
    [house addQuadCurveToPoint:CGPointMake(10.8, 18.2) controlPoint:CGPointMake(14, 16.8)];
    [house addLineToPoint:CGPointMake(10.8, 24.3)];
    [house addLineToPoint:CGPointMake(7.2, 24.3)];
    [house addQuadCurveToPoint:CGPointMake(5.7, 22.8) controlPoint:CGPointMake(5.7, 24.3)];
    [house addLineToPoint:CGPointMake(5.7, 13.2)];
    [house addQuadCurveToPoint:CGPointMake(3.5, 12.5) controlPoint:CGPointMake(3.2, 13.4)];
    [house addQuadCurveToPoint:CGPointMake(14, 3.5) controlPoint:CGPointMake(8.5, 7.5)];
    [house closePath];
    if (selected) {
        [house fill];
    } else {
        house.lineWidth = 2.0;
        house.lineJoinStyle = kCGLineJoinRound;
        house.lineCapStyle = kCGLineCapRound;
        [house stroke];
    }
    UIImage *img = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

static UIImage *DLG_SymbolForDouyinTabTitle(NSString *title, BOOL selected) {
    NSString *name = @"house";
    if ([title containsString:@"返回"]) {
        name = selected ? @"arrow.uturn.backward.circle.fill" : @"arrow.uturn.backward";
    } else if ([title containsString:@"刷新"]) {
        name = @"arrow.clockwise";
    } else if ([title containsString:@"首页"]) {
        return DLG_DrawnHomeIcon(selected);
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

@implementation DLGNativeTabBarDelegate
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    (void)gestureRecognizer;
    (void)otherGestureRecognizer;
    return YES;
}

- (void)handlePlusOverlayTap:(UIButton *)sender {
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
    if (suppressUntil && NSDate.date.timeIntervalSince1970 < suppressUntil.doubleValue) {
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
        NSMutableArray<NSString *> *labels = [NSMutableArray array];
        DLG_CollectLabels(targetBtn, targetBtn, labels);
        gDLGLastLongPressLog = [NSString stringWithFormat:
            @"matchedIdx=%ld buttons=%lu target=%@ labels=[%@] pt=(%.0f,%.0f)",
            (long)matchedIdx, (unsigned long)buttons.count,
            NSStringFromClass([targetBtn class]),
            [labels componentsJoinedByString:@", "], pt.x, pt.y];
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
        if (gr.state == UIGestureRecognizerStateBegan) {
            gDLGLastLongPressLog = [gDLGLastLongPressLog stringByAppendingFormat:@" canHandle=%d", canHandle ? 1 : 0];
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
            if (gr.state == UIGestureRecognizerStateBegan ||
                gr.state == UIGestureRecognizerStateEnded) {
                CGPoint inBtn = [proxy locationInView:targetBtn];
                UIViewController *pres = tbc.presentedViewController;
                gDLGLastLongPressLog = [gDLGLastLongPressLog stringByAppendingFormat:
                    @" state=%ld inBtn=(%.0f,%.0f) presented=%@",
                    (long)gr.state, inBtn.x, inBtn.y,
                    pres ? NSStringFromClass([pres class]) : @"nil"];
            }
        }
    }
    if (gr.state == UIGestureRecognizerStateEnded ||
        gr.state == UIGestureRecognizerStateCancelled ||
        gr.state == UIGestureRecognizerStateFailed) {
        objc_setAssociatedObject(hostBar, kDLGSuppressTapUntilKey,
            @(NSDate.date.timeIntervalSince1970 + 2.5),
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
            nativeBar = [[UITabBar alloc] initWithFrame:targetFrame];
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
            } else {
                NSUInteger barIdx = [hostContainer.subviews indexOfObjectIdenticalTo:bar];
                NSUInteger nativeIdx = [hostContainer.subviews indexOfObjectIdenticalTo:nativeBar];
                if (barIdx != NSNotFound && nativeIdx != barIdx + 1) {
                    [hostContainer insertSubview:nativeBar aboveSubview:bar];
                }
            }
            if (nativeBar.opaque) nativeBar.opaque = NO;
            if (!DLG_ColorIsClear(nativeBar.backgroundColor)) nativeBar.backgroundColor = nil;
            if (nativeBar.layer.backgroundColor != NULL) nativeBar.layer.backgroundColor = NULL;
        }

        if (nativeBar.hidden != !isOnRoot) nativeBar.hidden = !isOnRoot;
        if (nativeBar.alpha < 0.99 && isOnRoot) nativeBar.alpha = 1.0;
        if (nativeBar.userInteractionEnabled != isOnRoot) nativeBar.userInteractionEnabled = isOnRoot;

        if (!CGRectEqualToRect(nativeBar.frame, targetFrame)) {
            nativeBar.frame = targetFrame;
        }
        DLG_ApplyThemeToNativeTabBar(bar, nativeBar, -1.0);

        // Transparent overlay over plus item: tap triggers host plus without
        // native selection, so the glass slider never slides onto it.
        static const void *kDLGPlusOverlayKey = &kDLGPlusOverlayKey;
        UIButton *plusOverlay = objc_getAssociatedObject(bar, kDLGPlusOverlayKey);
        if (!plusOverlay) {
            plusOverlay = [UIButton buttonWithType:UIButtonTypeCustom];
            plusOverlay.backgroundColor = [UIColor clearColor];
            [plusOverlay addTarget:delegate action:@selector(handlePlusOverlayTap:)
                  forControlEvents:UIControlEventTouchUpInside];
            objc_setAssociatedObject(bar, kDLGPlusOverlayKey, plusOverlay,
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        {
            NSArray<UIView *> *btnsNow = DLG_OrderedTabButtons(bar);
            NSInteger plusIdx = -1;
            for (NSUInteger i = 0; i < btnsNow.count; i++) {
                if (DLG_IsPlusButton(btnsNow[i])) { plusIdx = (NSInteger)i; break; }
            }
            if (plusIdx >= 0 && btnsNow.count > 0 && isOnRoot) {
                CGFloat itemW = targetFrame.size.width / (CGFloat)btnsNow.count;
                plusOverlay.frame = CGRectMake(targetFrame.origin.x + itemW * plusIdx,
                                               targetFrame.origin.y, itemW, 56.0);
                plusOverlay.hidden = NO;
                if (plusOverlay.superview != hostContainer) {
                    [hostContainer addSubview:plusOverlay];
                } else {
                    [hostContainer bringSubviewToFront:plusOverlay];
                }
            } else {
                plusOverlay.hidden = YES;
            }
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

        NSArray<UIView *> *buttons = DLG_OrderedTabButtons(bar);
        if (buttons.count == 0) return;

        UIColor *badgeRed = [UIColor colorWithRed:254.0/255.0 green:44.0/255.0 blue:85.0/255.0 alpha:1.0];
        NSInteger syncedBtnIdx = DLG_MappedButtonIndexForTBC(tbc, buttons);

        BOOL isLightNow = DLG_ResolveIsLightMode(bar, -1.0);
        if (nativeBar.items.count != buttons.count) {
            NSMutableArray<UITabBarItem *> *items = [NSMutableArray arrayWithCapacity:buttons.count];
            for (NSUInteger i = 0; i < buttons.count; i++) {
                UIView *btn = buttons[i];
                UITabBarItem *item = nil;
                if (DLG_IsPlusButton(btn)) {
                    BOOL extracted = NO;
                    UIImage *plusImg = DLG_ExtractPlusImage(btn, &extracted);
                    item = [[UITabBarItem alloc] initWithTitle:nil image:plusImg selectedImage:plusImg];
                    objc_setAssociatedObject(item, kDLGPlusExtractedKey, @(extracted), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    objc_setAssociatedObject(item, kDLGPlusLightKey, @(isLightNow), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                } else {
                    NSString *title = DLG_BestLabelText(btn) ?: @"";
                    item = [[UITabBarItem alloc] initWithTitle:DLG_LocalizedTitle(title)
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
            if (createdNow) {
                [nativeBar setNeedsLayout];
                [nativeBar layoutIfNeeded];
            }
            return;
        }

        for (NSUInteger i = 0; i < buttons.count && i < nativeBar.items.count; i++) {
            UIView *btn = buttons[i];
            UITabBarItem *item = nativeBar.items[i];
            if (DLG_IsPlusButton(btn)) {
                if (item.title.length > 0) item.title = nil;
                NSNumber *wasExtracted = objc_getAssociatedObject(item, kDLGPlusExtractedKey);
                NSNumber *wasLight = objc_getAssociatedObject(item, kDLGPlusLightKey);
                if (!wasExtracted || !wasExtracted.boolValue || !wasLight || wasLight.boolValue != isLightNow) {
                    BOOL extracted = NO;
                    UIImage *plusImg = DLG_ExtractPlusImage(btn, &extracted);
                    if (extracted || !wasExtracted) {
                        item.image = plusImg;
                        item.selectedImage = plusImg;
                        objc_setAssociatedObject(item, kDLGPlusExtractedKey, @(extracted), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        objc_setAssociatedObject(item, kDLGPlusLightKey, @(isLightNow), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                }
                continue;
            }

            NSString *title = DLG_BestLabelText(btn);
            NSString *locTitle = title.length ? DLG_LocalizedTitle(title) : nil;
            if (locTitle.length > 0 && ![item.title isEqualToString:locTitle]) {
                item.title = locTitle;
                item.image = DLG_SymbolForDouyinTabTitle(title, NO);
                item.selectedImage = DLG_SymbolForDouyinTabTitle(title, YES);
            }
            if (![item.badgeColor isEqual:badgeRed]) {
                item.badgeColor = badgeRed;
            }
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
    @try {
        DLG_HideOriginalSubviews(bar);
        UITabBar *nativeBar = objc_getAssociatedObject(bar, kDLGNativeTabBarKey);
        if (nativeBar) {
            DLG_ApplyThemeToNativeTabBar(bar, nativeBar, progress);
            BOOL isLightNow = DLG_ResolveIsLightMode(bar, progress);
            NSArray<UIView *> *buttons = DLG_OrderedTabButtons(bar);
            for (NSUInteger i = 0; i < buttons.count && i < nativeBar.items.count; i++) {
                UIView *btn = buttons[i];
                if (!DLG_IsPlusButton(btn)) continue;
                UITabBarItem *item = nativeBar.items[i];
                NSNumber *wasLight = objc_getAssociatedObject(item, kDLGPlusLightKey);
                NSNumber *wasExtracted = objc_getAssociatedObject(item, kDLGPlusExtractedKey);
                if (!wasExtracted || !wasExtracted.boolValue || !wasLight || wasLight.boolValue != isLightNow) {
                    BOOL extracted = NO;
                    UIImage *plusImg = DLG_ExtractPlusImage(btn, &extracted);
                    if (extracted) {
                        item.image = plusImg;
                        item.selectedImage = plusImg;
                        objc_setAssociatedObject(item, kDLGPlusExtractedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                        objc_setAssociatedObject(item, kDLGPlusLightKey, @(isLightNow), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
                    }
                }
                break;
            }
        }
    } @finally {
        gInAdapterLayout = NO;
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
    if (!DLG_IsEnabled() || !superview) return NO;
    CGFloat sh = superview.bounds.size.height;
    CGFloat sw = superview.bounds.size.width;
    if (sh < 700.0 || sw < 300.0) return NO;
    if (fabs(frame.origin.y) > 1.0) return NO;
    if (fabs(frame.size.width - sw) > 2.0) return NO;
    CGFloat diff = sh - frame.size.height;
    return (diff >= 45.0 && diff <= 105.0);
}

static void hook_feedSetFrame(UIView *self, SEL _cmd, CGRect frame) {
    CGRect target = frame;
    if (DLG_ShouldExtendFeedFrame(target, self.superview)) {
        CGFloat diff = self.superview.bounds.size.height - target.size.height;
        objc_setAssociatedObject(self, kDLGFeedExtendedDeltaKey, @(diff), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        target.size.height = self.superview.bounds.size.height;
    }
    if (gOrigFeedSetFrame) {
        gOrigFeedSetFrame(self, _cmd, target);
    }
}

static void DLG_ExtendFeedCellSubtree(UIView *view, CGFloat sw, CGFloat targetH, NSUInteger depth) {
    if (!view || depth > 5) return;
    for (UIView *sub in view.subviews) {
        NSString *cls = NSStringFromClass([sub class]);
        if ([cls containsString:@"Interaction"] ||
            [cls containsString:@"Sticker"] ||
            [cls containsString:@"Element"] ||
            [cls containsString:@"Gradient"] ||
            [cls containsString:@"Progress"]) {
            continue;
        }
        CGRect f = sub.frame;
        if (fabs(f.origin.y) <= 1.0 && fabs(f.size.width - sw) <= 2.0) {
            CGFloat diff = targetH - f.size.height;
            if (diff >= 45.0 && diff <= 105.0) {
                f.size.height = targetH;
                sub.frame = f;
                [sub setNeedsLayout];
                [sub layoutIfNeeded];
            }
        }
        DLG_ExtendFeedCellSubtree(sub, sw, targetH, depth + 1);
    }
}

static void DLG_ExtendFeedCellIfNeeded(UITableViewCell *cell, CGFloat targetH) {
    if (!cell || targetH < 700.0) return;
    CGRect cf = cell.frame;
    CGFloat diff = targetH - cf.size.height;
    if (diff >= 45.0 && diff <= 105.0) {
        cf.size.height = targetH;
        cell.frame = cf;
    }
    CGRect cbf = cell.contentView.frame;
    if (targetH - cbf.size.height >= 45.0 && targetH - cbf.size.height <= 105.0) {
        cbf.size.height = targetH;
        cell.contentView.frame = cbf;
    }
    CGFloat sw = cell.bounds.size.width;
    if (sw >= 300.0) {
        DLG_ExtendFeedCellSubtree(cell.contentView, sw, targetH, 0);
    }
    if (diff >= 45.0 && diff <= 105.0) {
        [cell setNeedsLayout];
        [cell layoutIfNeeded];
    }
}

static void hook_feedTVCViewDidLayout(UIViewController *self, SEL _cmd) {
    if (gOrigFeedTVCViewDidLayout) {
        gOrigFeedTVCViewDidLayout(self, _cmd);
    }
    if (!DLG_IsEnabled() || !self.view) return;
    Class feedCls = NSClassFromString(@"AWEFeedTableView");
    if (!feedCls) return;
    for (UIView *sub in self.view.subviews) {
        if (![sub isKindOfClass:feedCls]) continue;
        if (DLG_ShouldExtendFeedFrame(sub.frame, self.view)) {
            CGRect f = sub.frame;
            CGFloat diff = self.view.bounds.size.height - f.size.height;
            objc_setAssociatedObject(sub, kDLGFeedExtendedDeltaKey, @(diff), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            f.size.height = self.view.bounds.size.height;
            sub.frame = f;
        }
        UITableView *tv = (UITableView *)sub;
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
}

static void hook_feedWillDisplayCell(id self, SEL _cmd, UITableView *tableView, UITableViewCell *cell, NSIndexPath *indexPath) {
    if (DLG_IsEnabled() && tableView && cell) {
        Class feedCls = NSClassFromString(@"AWEFeedTableView");
        if (feedCls && [tableView isKindOfClass:feedCls]) {
            if (tableView.separatorStyle != UITableViewCellSeparatorStyleNone) {
                tableView.separatorStyle = UITableViewCellSeparatorStyleNone;
            }
            CGFloat th = tableView.bounds.size.height;
            if (th >= 700.0) {
                DLG_ExtendFeedCellIfNeeded(cell, th);
            }
        }
    }
    if (gOrigFeedWillDisplayCell) {
        gOrigFeedWillDisplayCell(self, _cmd, tableView, cell, indexPath);
    }
    if (DLG_IsEnabled() && tableView && cell) {
        Class feedCls = NSClassFromString(@"AWEFeedTableView");
        if (feedCls && [tableView isKindOfClass:feedCls] && tableView.bounds.size.height >= 700.0) {
            DLG_ExtendFeedCellIfNeeded(cell, tableView.bounds.size.height);
        }
    }
}

static CGFloat hook_feedHeightForRow(id self, SEL _cmd, UITableView *tableView, NSIndexPath *indexPath) {
    CGFloat h = gOrigFeedHeightForRow ? gOrigFeedHeightForRow(self, _cmd, tableView, indexPath) : 0.0;
    if (!DLG_IsEnabled() || !tableView) return h;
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
    NSMutableArray<UIView *> *pq = [NSMutableArray arrayWithArray:v.subviews];
    NSUInteger pVisited = 0;
    while (pq.count > 0 && pVisited < 60) {
        UIView *sub = pq.firstObject;
        [pq removeObjectAtIndex:0];
        pVisited++;
        if (sub.bounds.size.height <= 6.0 && sub.bounds.size.width > 100.0) {
            sub.hidden = YES;
            sub.alpha = 0.0;
            if (!DLG_ColorIsClear(sub.backgroundColor)) sub.backgroundColor = [UIColor clearColor];
            if (sub.layer.backgroundColor != NULL) sub.layer.backgroundColor = NULL;
            sub.layer.shadowOpacity = 0.0f;
            sub.layer.borderWidth = 0.0f;
        }
        for (CALayer *sl in sub.layer.sublayers) {
            if ([sl isKindOfClass:[CAGradientLayer class]]) sl.hidden = YES;
        }
        [pq addObjectsFromArray:sub.subviews];
    }
}

static void hook_progressContainerLayoutSubviews(UIView *self, SEL _cmd) {
    if (gOrigProgressContainerLayout) {
        gOrigProgressContainerLayout(self, _cmd);
    }
    if (DLG_IsEnabled()) {
        DLG_CleanProgressContainerView(self);
    }
}

static void DLG_SoftenProgressTrackInView(UIView *root) {
    if (!root) return;
    Class progCls = NSClassFromString(@"AWEDPlayerProgressContainerView");
    if (!progCls) return;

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
    if (vc.additionalSafeAreaInsets.bottom > 0.5) {
        UIEdgeInsets cur = vc.additionalSafeAreaInsets;
        cur.bottom = 0.0;
        vc.additionalSafeAreaInsets = cur;
    }

    BOOL adjusted = NO;
    if (DLG_IsEnabled() && !gInInteractionLayout && vc.view && vc.view.superview) {
        CGFloat delta = DLG_AncestorExtendedFeedDelta(vc.view);
        CGFloat sh = vc.view.superview.bounds.size.height;
        if (delta >= 45.0 && delta <= 105.0 && sh >= 700.0) {
            CGFloat targetH = sh - delta;
            CGRect f = vc.view.frame;
            if (fabs(f.origin.y) <= 1.0 && f.size.height > targetH + 1.0) {
                f.size.height = targetH;
                vc.view.frame = f;
                adjusted = YES;
            }
        }
    }

    if (orig) {
        orig(vc, _cmd);
    }

    if (adjusted) {
        [vc.view setNeedsLayout];
    }

    if (softenProgress && DLG_IsEnabled() && vc.view.superview) {
        DLG_SoftenProgressTrackInView(vc.view.superview);
    }
}

static void hook_interactionViewDidLayout(UIViewController *self, SEL _cmd) {
    DLG_RunOverlayLayoutHook(self, _cmd, gOrigInteractionViewDidLayout, YES);
}

static void hook_dcFeedViewDidLayout(UIViewController *self, SEL _cmd) {
    if (gOrigDCFeedViewDidLayout) {
        gOrigDCFeedViewDidLayout(self, _cmd);
    }
    if (!DLG_IsEnabled() || !self.view) return;
    CGFloat sh = self.view.bounds.size.height;
    CGFloat sw = self.view.bounds.size.width;
    if (sh < 700.0 || sw < 300.0) return;

    for (UIView *sub in self.view.subviews) {
        if (![sub isKindOfClass:[UICollectionView class]]) continue;
        UICollectionView *cv = (UICollectionView *)sub;
        CGRect f = cv.frame;
        if (fabs(f.size.width - sw) > 2.0) continue;
        CGFloat endY = f.origin.y + f.size.height;
        CGFloat diff = sh - endY;
        if (diff >= 45.0 && diff <= 105.0) {
            f.size.height = sh - f.origin.y;
            cv.frame = f;
            UIEdgeInsets inset = cv.contentInset;
            if (inset.bottom < diff) {
                inset.bottom = diff;
                cv.contentInset = inset;
            }
        }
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
    if (!view || depth > 16 || view.hidden || view.alpha <= 0.01) return;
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
                [view setNeedsLayout];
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
    if (!view || depth > 16) return;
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
    if (!vc || !vc.view) return;
    if (!DLG_IsEnabled()) {
        DLG_ResetTransformSubtree(vc.view, 0);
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

static void hook_liveStreamViewLayout(UIView *self, SEL _cmd) {
    if (gOrigLiveStreamViewLayout) {
        gOrigLiveStreamViewLayout(self, _cmd);
    }
    if (!DLG_IsEnabled()) return;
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
    if (gOrigMallViewDidLayout) {
        gOrigMallViewDidLayout(self, _cmd);
    }
    if (!DLG_IsEnabled() || !self.view) return;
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
            CGRect f = sub.frame;
            if (fabs(f.origin.y) <= 1.0 && fabs(f.size.width - sw) <= 2.0) {
                CGFloat diff = sh - f.size.height;
                if (diff >= 45.0 && diff <= 105.0) {
                    f.size.height = sh;
                    sub.frame = f;
                    [sub setNeedsLayout];
                }
            }
        }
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
        DLG_ApplyAdapterToBar(self);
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
        DLG_ApplyAdapterToBar(self);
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

    IMP origLayout = NULL;
    if (DLG_SwizzleInstanceMethod(barCls, @selector(layoutSubviews), (IMP)hook_layoutSubviews, &origLayout)) {
        gOrigLayoutSubviews = (void (*)(UIView *, SEL))origLayout;
    }

    IMP origSetHidden = NULL;
    if (DLG_SwizzleInstanceMethod(barCls, @selector(setHidden:), (IMP)hook_barSetHidden, &origSetHidden)) {
        gOrigBarSetHidden = (void (*)(UIView *, SEL, BOOL))origSetHidden;
    }

    IMP origSetAlpha = NULL;
    if (DLG_SwizzleInstanceMethod(barCls, @selector(setAlpha:), (IMP)hook_barSetAlpha, &origSetAlpha)) {
        gOrigBarSetAlpha = (void (*)(UIView *, SEL, CGFloat))origSetAlpha;
    }

    SEL updSel = NSSelectorFromString(@"updateTabBarButtons:");
    if (class_getInstanceMethod(barCls, updSel)) {
        IMP origUpd = NULL;
        if (DLG_SwizzleInstanceMethod(barCls, updSel, (IMP)hook_updateTabBarButtons, &origUpd)) {
            gOrigUpdateTabBarButtons = (void (*)(UIView *, SEL, id))origUpd;
        }
    }
    SEL updAnimSel = NSSelectorFromString(@"updateTabBarButtons:animated:");
    if (class_getInstanceMethod(barCls, updAnimSel)) {
        IMP origUpdAnim = NULL;
        if (DLG_SwizzleInstanceMethod(barCls, updAnimSel, (IMP)hook_updateTabBarButtonsAnim, &origUpdAnim)) {
            gOrigUpdateTabBarButtonsAnim = (void (*)(UIView *, SEL, id, BOOL))origUpdAnim;
        }
    }

    Class tbcCls = NSClassFromString(@"AWENormalModeTabBarController");
    if (tbcCls) {
        IMP origTBC = NULL;
        if (DLG_SwizzleInstanceMethod(tbcCls, @selector(viewDidLayoutSubviews), (IMP)hook_tbcViewDidLayoutSubviews, &origTBC)) {
            gOrigTBCViewDidLayoutSubviews = (void (*)(UIViewController *, SEL))origTBC;
        }
        SEL sepSel = NSSelectorFromString(@"updateBottomTabSeparatorLineHidden:");
        if (class_getInstanceMethod(tbcCls, sepSel)) {
            IMP origSep = NULL;
            if (DLG_SwizzleInstanceMethod(tbcCls, sepSel, (IMP)hook_updateBottomTabSeparatorLineHidden, &origSep)) {
                gOrigUpdateSepHidden = (void (*)(UIViewController *, SEL, BOOL))origSep;
            }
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

    Class feedTableCls = NSClassFromString(@"AWEFeedTableView");
    if (feedTableCls) {
        IMP orig = NULL;
        if (DLG_SwizzleInstanceMethod(feedTableCls, @selector(setFrame:), (IMP)hook_feedSetFrame, &orig)) {
            gOrigFeedSetFrame = (void (*)(UIView *, SEL, CGRect))orig;
        }
    }

    Class feedTVCCls = NSClassFromString(@"AWEFeedTableViewController");
    if (feedTVCCls) {
        IMP origLayoutTVC = NULL;
        if (DLG_SwizzleInstanceMethod(feedTVCCls, @selector(viewDidLayoutSubviews), (IMP)hook_feedTVCViewDidLayout, &origLayoutTVC)) {
            gOrigFeedTVCViewDidLayout = (void (*)(UIViewController *, SEL))origLayoutTVC;
        }
        SEL hSel = @selector(tableView:heightForRowAtIndexPath:);
        if (class_getInstanceMethod(feedTVCCls, hSel)) {
            IMP origH = NULL;
            if (DLG_SwizzleInstanceMethod(feedTVCCls, hSel, (IMP)hook_feedHeightForRow, &origH)) {
                gOrigFeedHeightForRow = (CGFloat (*)(id, SEL, UITableView *, NSIndexPath *))origH;
            }
        }
        SEL wdSel = @selector(tableView:willDisplayCell:forRowAtIndexPath:);
        if (class_getInstanceMethod(feedTVCCls, wdSel)) {
            IMP origWD = NULL;
            if (DLG_SwizzleInstanceMethod(feedTVCCls, wdSel, (IMP)hook_feedWillDisplayCell, &origWD)) {
                gOrigFeedWillDisplayCell = (void (*)(id, SEL, UITableView *, UITableViewCell *, NSIndexPath *))origWD;
            }
        }
    }

    Class interactionCls = NSClassFromString(@"AWEPlayInteractionViewController");
    if (interactionCls) {
        IMP origInt = NULL;
        if (DLG_SwizzleInstanceMethod(interactionCls, @selector(viewDidLayoutSubviews), (IMP)hook_interactionViewDidLayout, &origInt)) {
            gOrigInteractionViewDidLayout = (void (*)(UIViewController *, SEL))origInt;
        }
    }

    Class progCls = NSClassFromString(@"AWEDPlayerProgressContainerView");
    if (progCls) {
        IMP origProg = NULL;
        if (DLG_SwizzleInstanceMethod(progCls, @selector(layoutSubviews), (IMP)hook_progressContainerLayoutSubviews, &origProg)) {
            gOrigProgressContainerLayout = (void (*)(UIView *, SEL))origProg;
        }
    }

    Class dcFeedCls = NSClassFromString(@"AWEDCFeedListViewController");
    if (dcFeedCls) {
        IMP origDC = NULL;
        if (DLG_SwizzleInstanceMethod(dcFeedCls, @selector(viewDidLayoutSubviews), (IMP)hook_dcFeedViewDidLayout, &origDC)) {
            gOrigDCFeedViewDidLayout = (void (*)(UIViewController *, SEL))origDC;
        }
    }

    Class livePreCls = NSClassFromString(@"AWELiveNewPreStreamViewController");
    if (livePreCls) {
        IMP origLive = NULL;
        if (DLG_SwizzleInstanceMethod(livePreCls, @selector(viewDidLayoutSubviews), (IMP)hook_livePreStreamViewDidLayout, &origLive)) {
            gOrigLivePreStreamViewDidLayout = (void (*)(UIViewController *, SEL))origLive;
        }
        SEL prepSel = NSSelectorFromString(@"prepareForElementsDisplay");
        if (class_getInstanceMethod(livePreCls, prepSel)) {
            IMP origPrep = NULL;
            if (DLG_SwizzleInstanceMethod(livePreCls, prepSel, (IMP)hook_livePreStreamPrepareDisplay, &origPrep)) {
                gOrigLivePreStreamPrepareDisplay = (void (*)(UIViewController *, SEL))origPrep;
            }
        }
        SEL ctrSel = NSSelectorFromString(@"layoutCenterContainer");
        if (class_getInstanceMethod(livePreCls, ctrSel)) {
            IMP origCtr = NULL;
            if (DLG_SwizzleInstanceMethod(livePreCls, ctrSel, (IMP)hook_livePreStreamLayoutCenter, &origCtr)) {
                gOrigLivePreStreamLayoutCenter = (void (*)(UIViewController *, SEL))origCtr;
            }
        }
        IMP origAppear = NULL;
        if (DLG_SwizzleInstanceMethod(livePreCls, @selector(viewDidAppear:), (IMP)hook_livePreStreamViewDidAppear, &origAppear)) {
            gOrigLivePreStreamViewDidAppear = (void (*)(UIViewController *, SEL, BOOL))origAppear;
        }
    }

    Class liveStreamViewCls = NSClassFromString(@"AWELivePreStreamView");
    if (liveStreamViewCls) {
        IMP origStream = NULL;
        if (DLG_SwizzleInstanceMethod(liveStreamViewCls, @selector(layoutSubviews), (IMP)hook_liveStreamViewLayout, &origStream)) {
            gOrigLiveStreamViewLayout = (void (*)(UIView *, SEL))origStream;
        }
    }

    Class mallCls = NSClassFromString(@"AWEECNewBottomMallViewController");
    if (mallCls) {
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
