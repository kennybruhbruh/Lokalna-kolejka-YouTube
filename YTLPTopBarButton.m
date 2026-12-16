#import "YTLPTopBarButton.h"
#import "YTLPLocalization.h"
#import "YTLPToast.h"
#import "LocalQueueViewController.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

// The button is placed purely by geometry: the row of YouTube's own round buttons at the top of the
// screen is detected from the live view hierarchy, so no YouTube class names are needed. That keeps it
// working across YouTube versions, but it also means the placement can only be verified on a device.

static const NSInteger kYTLPTopBarTag = 0x59544C51;   // "YTLQ"
static const CGFloat kYTLPTopZoneMaxY = 170.0;         // the header lives in the top part of the window
static const NSUInteger kYTLPScanBudget = 2500;        // max views visited per scan

#pragma mark - Settings

static BOOL ytlp_topBarEnabled(void) {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    if ([defaults objectForKey:@"ytlp_show_topbar_button"] == nil) return YES;
    return [defaults boolForKey:@"ytlp_show_topbar_button"];
}

static BOOL ytlp_diagnosticsOn(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"ytlp_diagnostics_enabled"];
}

#pragma mark - Window / hierarchy helpers

static UIWindow *ytlp_activeWindow(void) {
    UIWindow *fallback = nil;
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.hidden) continue;
            if (window.isKeyWindow) return window;
            if (!fallback && window.windowLevel == UIWindowLevelNormal) fallback = window;
        }
    }
    return fallback;
}

// The player's own overlay has round buttons in the same band (minimize, cast, captions, settings...).
// They must never be taken for the header row.
static BOOL ytlp_inPlayerUI(UIView *view) {
    for (UIView *v = view; v; v = v.superview) {
        NSString *name = NSStringFromClass([v class]);
        if ([name containsString:@"Player"] || [name containsString:@"Overlay"] || [name containsString:@"Watch"]
            || [name containsString:@"Engagement"] || [name containsString:@"Scrubber"]) {
            return YES;
        }
    }
    return NO;
}

static void ytlp_collectCandidates(UIView *view, UIWindow *window, NSMutableArray<UIView *> *out, NSUInteger *budget) {
    if (*budget == 0) return;
    (*budget)--;
    if (view.tag == kYTLPTopBarTag) return;                // never look at our own button
    if (view.hidden || view.alpha < 0.05) return;

    CGRect r = [view convertRect:view.bounds toView:window];
    if (CGRectGetMinY(r) > kYTLPTopZoneMaxY || CGRectGetMaxY(r) < 0.0) return;   // outside the header zone

    if (view != window) {
        CGFloat w = CGRectGetWidth(r), h = CGRectGetHeight(r);
        CGFloat cy = CGRectGetMidY(r);
        // a round button of the header: roughly square, button sized, vertically in the header band
        if (w >= 34.0 && w <= 52.0 && h >= 34.0 && h <= 52.0 && fabs(w - h) <= 6.0 && cy >= 45.0 && cy <= 140.0) {
            if (!ytlp_inPlayerUI(view)) [out addObject:view];
        }
    }
    for (UIView *sub in view.subviews) {
        ytlp_collectCandidates(sub, window, out, budget);
    }
}

// Finds the row of YouTube's round header buttons. Returns @{view, gap, size} for its leftmost button.
static NSDictionary *ytlp_findNavRow(UIWindow *window) {
    NSMutableArray<UIView *> *candidates = [NSMutableArray array];
    NSUInteger budget = kYTLPScanBudget;
    ytlp_collectCandidates(window, window, candidates, &budget);
    if (candidates.count == 0) return nil;

    // Window-space frames, de-duplicated (a button and its inner background share the same rect)
    NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
    for (UIView *v in candidates) {
        CGRect r = [v convertRect:v.bounds toView:window];
        BOOL duplicate = NO;
        for (NSDictionary *item in items) {
            CGRect o = [item[@"rect"] CGRectValue];
            if (fabs(CGRectGetMidX(o) - CGRectGetMidX(r)) < 2.0 && fabs(CGRectGetMidY(o) - CGRectGetMidY(r)) < 2.0) { duplicate = YES; break; }
        }
        if (!duplicate) [items addObject:@{@"view": v, @"rect": [NSValue valueWithCGRect:r]}];
    }

    // Group buttons that sit on the same horizontal line and have the same size
    NSArray<NSDictionary *> *best = nil;
    for (NSDictionary *seed in items) {
        CGRect s = [seed[@"rect"] CGRectValue];
        NSMutableArray<NSDictionary *> *row = [NSMutableArray array];
        for (NSDictionary *item in items) {
            CGRect r = [item[@"rect"] CGRectValue];
            if (fabs(CGRectGetMidY(r) - CGRectGetMidY(s)) <= 4.0 && fabs(CGRectGetWidth(r) - CGRectGetWidth(s)) <= 4.0) [row addObject:item];
        }
        if (!best || row.count > best.count) best = row;
    }
    if (best.count == 0) return nil;

    best = [best sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        CGFloat ax = CGRectGetMinX([a[@"rect"] CGRectValue]), bx = CGRectGetMinX([b[@"rect"] CGRectValue]);
        return ax < bx ? NSOrderedAscending : (ax > bx ? NSOrderedDescending : NSOrderedSame);
    }];

    CGRect first = [best.firstObject[@"rect"] CGRectValue];
    CGRect last = [best.lastObject[@"rect"] CGRectValue];
    CGFloat width = CGRectGetWidth(window.bounds);
    // The header buttons are at the right edge. Two or more are a sure sign, a single one must be far right.
    if (CGRectGetMaxX(last) < width * 0.8) return nil;
    if (best.count == 1 && CGRectGetMidX(first) < width * 0.85) return nil;

    CGFloat gap = 4.0;
    if (best.count >= 2) {
        CGRect second = [best[1][@"rect"] CGRectValue];
        gap = MIN(12.0, MAX(2.0, CGRectGetMinX(second) - CGRectGetMaxX(first)));
    }
    CGFloat size = MIN(48.0, MAX(36.0, CGRectGetHeight(first)));
    return @{@"view": best.firstObject[@"view"], @"gap": @(gap), @"size": @(size)};
}

static void ytlp_dumpTopZone(UIView *view, UIWindow *window, int depth, NSMutableString *out, NSUInteger *lines) {
    if (*lines > 260) return;
    CGRect r = [view convertRect:view.bounds toView:window];
    if (CGRectGetMinY(r) > kYTLPTopZoneMaxY + 20.0 || CGRectGetMaxY(r) < 0.0) return;
    (*lines)++;
    [out appendFormat:@"%*s%@ x=%.0f y=%.0f w=%.0f h=%.0f a=%.2f%@%@\n", depth * 2, "", NSStringFromClass([view class]),
        CGRectGetMinX(r), CGRectGetMinY(r), CGRectGetWidth(r), CGRectGetHeight(r), view.alpha,
        view.hidden ? @" hidden" : @"", view.userInteractionEnabled ? @" ui" : @""];
    if (view.hidden) return;
    for (UIView *sub in view.subviews) ytlp_dumpTopZone(sub, window, depth + 1, out, lines);
}

#pragma mark - Button

@interface YTLPTopBarController : NSObject
+ (instancetype)shared;
- (void)start;
- (void)tapped;
@end

static UIView *ytlp_makeButtonContainer(CGFloat size, id target) {
    UIVisualEffect *effect = nil;
    BOOL glass = NO;

    // Liquid Glass (iOS 26+). Looked up at runtime: the build SDK predates it.
    Class glassClass = NSClassFromString(@"UIGlassEffect");
    SEL glassSel = sel_getUid("effectWithStyle:");
    if (glassClass && [glassClass respondsToSelector:glassSel]) {
        id candidate = ((id (*)(id, SEL, NSInteger))objc_msgSend)(glassClass, glassSel, 0);   // 0 = regular
        if ([candidate isKindOfClass:[UIVisualEffect class]]) {
            @try { [candidate setValue:@YES forKey:@"interactive"]; } @catch (__unused NSException *e) {}
            effect = candidate;
            glass = YES;
        }
    }
    if (!effect) effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];

    UIVisualEffectView *container = [[UIVisualEffectView alloc] initWithEffect:effect];
    container.tag = kYTLPTopBarTag;
    container.frame = CGRectMake(0.0, 0.0, size, size);

    BOOL capsule = NO;
    Class cornerClass = NSClassFromString(@"UICornerConfiguration");
    SEL capsuleSel = sel_getUid("capsuleConfiguration");
    if (glass && cornerClass && [cornerClass respondsToSelector:capsuleSel]) {
        id configuration = ((id (*)(id, SEL))objc_msgSend)(cornerClass, capsuleSel);
        @try { [container setValue:configuration forKey:@"cornerConfiguration"]; capsule = (configuration != nil); } @catch (__unused NSException *e) {}
    }
    if (!capsule) {
        container.layer.cornerRadius = size / 2.0;
        container.layer.cornerCurve = kCACornerCurveContinuous;
        container.clipsToBounds = YES;
    }
    if (!glass) {
        // Without glass: a hairline rim that adapts to light/dark, like the native buttons
        container.layer.borderWidth = 0.5;
        container.layer.borderColor = [UIColor separatorColor].CGColor;
    }

    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.frame = container.contentView.bounds;
    button.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    button.tintColor = [UIColor labelColor];   // follows the light/dark appearance
    UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:19.0 weight:UIImageSymbolWeightMedium];
    UIImage *icon = [UIImage systemImageNamed:@"text.line.first.and.arrowtriangle.forward" withConfiguration:config];
    if (!icon) icon = [UIImage systemImageNamed:@"list.bullet" withConfiguration:config];
    [button setImage:icon forState:UIControlStateNormal];
    button.accessibilityLabel = YTLPLocalizedString(@"Local Queue");
    [button addTarget:target action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    [container.contentView addSubview:button];
    return container;
}

@implementation YTLPTopBarController {
    UIView *_container;
    __weak UIView *_anchor;
    CGFloat _gap;
    CGFloat _size;
    CFTimeInterval _lastScan;
    CFTimeInterval _failingSince;
    BOOL _started;
    BOOL _dumped;
}

+ (instancetype)shared {
    static YTLPTopBarController *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{ instance = [[YTLPTopBarController alloc] init]; });
    return instance;
}

- (void)start {
    if (_started) return;
    _started = YES;
    CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    link.preferredFramesPerSecond = 20;   // enough to follow the header while it collapses
    [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
}

- (void)detach {
    [_container removeFromSuperview];
    _container = nil;
    _anchor = nil;
}

- (void)tapped {
    Class utils = objc_getClass("YTUIUtils");
    SEL topSel = sel_getUid("topViewControllerForPresenting");
    UIViewController *top = nil;
    if (utils && [utils respondsToSelector:topSel]) {
        top = ((id (*)(id, SEL))objc_msgSend)(utils, topSel);
    }
    if (!top) {
        top = ytlp_activeWindow().rootViewController;
        while (top.presentedViewController) top = top.presentedViewController;
    }
    if (!top) return;
    YTLPLocalQueueViewController *vc = [[YTLPLocalQueueViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    [top presentViewController:nav animated:YES completion:nil];
}

- (void)reportFailureIfNeeded:(UIWindow *)window {
    CFTimeInterval now = CACurrentMediaTime();
    if (_failingSince == 0) _failingSince = now;
    // Diagnostics: if the header row can't be found for a while, copy the top of the view tree once
    if (_dumped || !ytlp_diagnosticsOn() || now - _failingSince < 8.0) return;
    _dumped = YES;
    NSMutableString *dump = [NSMutableString stringWithFormat:@"YTLocalQueue top bar debug (window %.0fx%.0f)\n",
        CGRectGetWidth(window.bounds), CGRectGetHeight(window.bounds)];
    NSUInteger lines = 0;
    ytlp_dumpTopZone(window, window, 0, dump, &lines);
    [UIPasteboard generalPasteboard].string = dump;
    YTLPShowToast(YTLPLocalizedString(@"Top bar layout data copied to the clipboard"));
}

- (void)tick:(CADisplayLink *)link {
    if (!ytlp_topBarEnabled()) { [self detach]; return; }

    UIWindow *window = ytlp_activeWindow();
    if (!window) { [self detach]; return; }
    // Something is presented over the app (sheet, queue, ...): the header is not reachable
    if (window.rootViewController.presentedViewController) { _container.hidden = YES; return; }
    // Landscape on iPhone: a different header (or none), keep out of the way
    if ([UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPhone
        && CGRectGetWidth(window.bounds) > CGRectGetHeight(window.bounds)) { _container.hidden = YES; return; }

    CFTimeInterval now = CACurrentMediaTime();
    UIView *anchor = _anchor;
    BOOL anchorValid = anchor && anchor.window == window && anchor.superview;
    if (!anchorValid || now - _lastScan > 1.5) {
        if (!anchorValid && now - _lastScan < 0.7) { _container.hidden = YES; return; }   // rate limit
        _lastScan = now;
        NSDictionary *found = ytlp_findNavRow(window);
        if (!found) {
            [self detach];
            [self reportFailureIfNeeded:window];
            return;
        }
        _failingSince = 0;
        anchor = found[@"view"];
        _anchor = anchor;
        _gap = [found[@"gap"] doubleValue];
        _size = [found[@"size"] doubleValue];
    }
    [self placeNextToAnchor:anchor inWindow:window];
}

- (void)placeNextToAnchor:(UIView *)anchor inWindow:(UIWindow *)window {
    CGRect anchorRect = [anchor convertRect:anchor.bounds toView:window];
    CGRect target = CGRectMake(CGRectGetMinX(anchorRect) - _gap - _size,
                               CGRectGetMinY(anchorRect) + (CGRectGetHeight(anchorRect) - _size) / 2.0,
                               _size, _size);

    // Not enough room left of the buttons (the logo / a title lives there): do not draw over it
    if (CGRectGetMinX(target) < 120.0) { [self detach]; return; }

    // Host: the closest ancestor of the buttons that is big enough to contain our button. Living inside the
    // header's own view tree makes it move and hide together with the header.
    UIView *host = _container.superview;
    BOOL hostUsable = host && [anchor isDescendantOfView:host]
        && CGRectContainsRect(CGRectInset([host convertRect:host.bounds toView:window], -1.0, -1.0), target);
    if (!hostUsable) {
        host = nil;
        for (UIView *candidate = anchor.superview; candidate && candidate != window; candidate = candidate.superview) {
            CGRect cr = [candidate convertRect:candidate.bounds toView:window];
            if (CGRectContainsRect(CGRectInset(cr, -1.0, -1.0), target)) { host = candidate; break; }
        }
        if (!host) { [self detach]; return; }
    }

    BOOL created = NO;
    if (!_container) {
        _container = ytlp_makeButtonContainer(_size, self);
        _container.alpha = 0.0;
        created = YES;
    }
    if (_container.superview != host) {
        [_container removeFromSuperview];
        [host addSubview:_container];
    } else if (host.subviews.lastObject != _container) {
        [host bringSubviewToFront:_container];
    }

    CGRect frame = [host convertRect:target fromView:window];
    if (!CGRectEqualToRect(_container.frame, frame)) _container.frame = frame;
    if (_container.layer.cornerRadius > 0.0) _container.layer.cornerRadius = CGRectGetWidth(frame) / 2.0;

    // Follow the visibility of the native buttons (they fade out while scrolling, etc.)
    CGFloat alpha = 1.0;
    BOOL hidden = NO;
    for (UIView *v = anchor; v && v != host; v = v.superview) {
        alpha *= v.alpha;
        if (v.hidden) hidden = YES;
    }
    _container.hidden = hidden;
    if (created) {
        [UIView animateWithDuration:0.2 animations:^{ self->_container.alpha = alpha; }];
    } else if (fabs(_container.alpha - alpha) > 0.01) {
        _container.alpha = alpha;
    }
}

@end

void YTLPTopBarButtonStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[YTLPTopBarController shared] start];
    });
}
