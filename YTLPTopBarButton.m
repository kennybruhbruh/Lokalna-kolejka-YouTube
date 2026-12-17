#import "YTLPTopBarButton.h"
#import "YTLPLocalization.h"
#import "YTLPToast.h"
#import "LocalQueueViewController.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

// The button is placed purely by geometry: the row of YouTube's own round buttons at the top of the
// screen is detected from the live view hierarchy, so no YouTube class names are needed. Its look copies
// the native buttons: Liquid Glass when the native buttons sit on glass, a plain icon when they do not
// (older YouTube versions). That keeps it working across YouTube versions, but it also means the
// placement can only be verified on a device; long-press the button with "Diagnostics" on to copy the
// layout data.

static const NSInteger kYTLPTopBarTag = 0x59544C51;   // "YTLQ"
static const CGFloat kYTLPTopZoneMaxY = 170.0;         // the header lives in the top part of the window
static const NSUInteger kYTLPScanBudget = 2500;        // max views visited per scan

typedef NS_ENUM(NSInteger, YTLPBarStyle) {
    YTLPBarStyleGlass,   // Liquid Glass (iOS 26+), native buttons sit on glass
    YTLPBarStyleBlur,    // native buttons sit on a background but UIGlassEffect is not available
    YTLPBarStylePlain,   // native buttons are plain icons (older YouTube header)
};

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

// Finds the row of YouTube's round header buttons.
// Returns @{view (leftmost button), pitch (distance between the centers of neighbours), size}.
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

    CGFloat size = MIN(48.0, MAX(36.0, CGRectGetHeight(first)));
    // Center-to-center distance: right for glass circles (size + gap) and for plain icons whose hit areas touch
    CGFloat pitch = size + 4.0;
    if (best.count >= 2) {
        CGRect second = [best[1][@"rect"] CGRectValue];
        pitch = MIN(60.0, MAX(36.0, CGRectGetMidX(second) - CGRectGetMidX(first)));
    }
    return @{@"view": best.firstObject[@"view"], @"pitch": @(pitch), @"size": @(size)};
}

#pragma mark - Native style detection

static BOOL ytlp_glassAvailable(void) {
    Class glassClass = NSClassFromString(@"UIGlassEffect");
    return glassClass && [glassClass respondsToSelector:sel_getUid("effectWithStyle:")];
}

// Does this view (or something close below it) draw a glass / blur / round filled background?
static BOOL ytlp_looksGlassy(UIView *view, int depth) {
    if (depth > 4) return NO;
    NSString *name = NSStringFromClass([view class]);
    if ([view isKindOfClass:[UIVisualEffectView class]] || [name containsString:@"Glass"]
        || [name containsString:@"VisualEffect"] || [name containsString:@"Blur"]) {
        return YES;
    }
    CGFloat w = CGRectGetWidth(view.bounds);
    if (w > 20.0 && view.layer.cornerRadius >= w * 0.4) {
        CGColorRef bg = view.layer.backgroundColor;
        if ((bg && CGColorGetAlpha(bg) > 0.03) || view.layer.borderWidth > 0.1) return YES;
    }
    for (UIView *sub in view.subviews) {
        if (sub.tag != kYTLPTopBarTag && ytlp_looksGlassy(sub, depth + 1)) return YES;
    }
    return NO;
}

static BOOL ytlp_framesOverlap(CGRect a, CGRect b) {
    CGRect i = CGRectIntersection(a, b);
    return !CGRectIsNull(i) && CGRectGetWidth(i) > 1.0 && CGRectGetHeight(i) > 1.0;
}

static YTLPBarStyle ytlp_styleForAnchor(UIView *anchor) {
    BOOL glassy = ytlp_looksGlassy(anchor, 0);
    if (!glassy && anchor.superview) {
        // The background can be a sibling that sits behind the button
        for (UIView *sibling in anchor.superview.subviews) {
            if (sibling == anchor || sibling.tag == kYTLPTopBarTag) continue;
            if (ytlp_framesOverlap(sibling.frame, anchor.frame) && ytlp_looksGlassy(sibling, 1)) { glassy = YES; break; }
        }
    }
    if (!glassy) return YTLPBarStylePlain;
    return ytlp_glassAvailable() ? YTLPBarStyleGlass : YTLPBarStyleBlur;
}

static NSString *ytlp_styleName(YTLPBarStyle style) {
    switch (style) {
        case YTLPBarStyleGlass: return @"glass";
        case YTLPBarStyleBlur: return @"blur";
        default: return @"plain";
    }
}

#pragma mark - Icon

// A glyph that fits a box, like the native icons (they are about 21x21pt, measured on screen). The SF Symbol is
// wide (about 1.4:1), so at a fixed point size it came out far larger than its neighbours.
static UIImage *ytlp_fittedSymbol(NSString *name, CGSize box, UIImageSymbolWeight weight) {
    const CGFloat probeSize = 20.0;
    UIImage *probe = [UIImage systemImageNamed:name
                             withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:probeSize weight:weight]];
    if (!probe) return nil;
    CGSize natural = probe.size;
    if (natural.width < 1.0 || natural.height < 1.0) return probe;
    CGFloat factor = MIN(box.width / natural.width, box.height / natural.height);
    UIImage *fitted = [UIImage systemImageNamed:name
                              withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:probeSize * factor weight:weight]];
    return fitted ?: probe;
}

#pragma mark - Diagnostics

static void ytlp_dumpView(UIView *view, UIWindow *window, CGFloat maxY, int depth, int maxDepth, NSMutableString *out, NSUInteger *lines) {
    if (*lines > 300 || depth > maxDepth) return;
    CGRect r = [view convertRect:view.bounds toView:window];
    if (CGRectGetMinY(r) > maxY || CGRectGetMaxY(r) < 0.0) return;
    (*lines)++;
    CGColorRef bg = view.layer.backgroundColor;
    [out appendFormat:@"%*s%@ x=%.0f y=%.0f w=%.0f h=%.0f a=%.2f r=%.0f bg=%.2f bw=%.1f%@%@\n", depth * 2, "",
        NSStringFromClass([view class]),
        CGRectGetMinX(r), CGRectGetMinY(r), CGRectGetWidth(r), CGRectGetHeight(r), view.alpha,
        view.layer.cornerRadius, bg ? CGColorGetAlpha(bg) : 0.0, view.layer.borderWidth,
        view.hidden ? @" hidden" : @"", view.userInteractionEnabled ? @" ui" : @""];
    if (view.hidden) return;
    for (UIView *sub in view.subviews) ytlp_dumpView(sub, window, maxY, depth + 1, maxDepth, out, lines);
}

static void ytlp_copyLayoutDump(UIWindow *window, UIView *anchor, YTLPBarStyle style, CGFloat pitch, CGFloat size, NSString *reason, NSString *extra) {
    NSMutableString *dump = [NSMutableString stringWithFormat:@"YTLocalQueue top bar debug (%@)\nwindow %.0fx%.0f\n",
        reason, CGRectGetWidth(window.bounds), CGRectGetHeight(window.bounds)];
    if (anchor) {
        [dump appendFormat:@"anchor=%@ style=%@ pitch=%.1f size=%.1f glassAvailable=%d %@\n",
            NSStringFromClass([anchor class]), ytlp_styleName(style), pitch, size, ytlp_glassAvailable(), extra ?: @""];
        [dump appendString:@"--- anchor subtree ---\n"];
        NSUInteger anchorLines = 0;
        ytlp_dumpView(anchor, window, 10000.0, 0, 5, dump, &anchorLines);
    }
    [dump appendString:@"--- top zone ---\n"];
    NSUInteger lines = 0;
    ytlp_dumpView(window, window, kYTLPTopZoneMaxY + 20.0, 0, 12, dump, &lines);
    [UIPasteboard generalPasteboard].string = dump;
    YTLPShowToast(YTLPLocalizedString(@"Top bar layout data copied to the clipboard"));
}

#pragma mark - Button

@interface YTLPTopBarController : NSObject
+ (instancetype)shared;
- (void)start;
- (void)tapped;
- (void)longPressed:(UILongPressGestureRecognizer *)gesture;
@end

static UIView *ytlp_makeButtonContainer(CGFloat size, YTLPBarStyle style, id target) {
    UIView *container = nil;

    if (style == YTLPBarStylePlain) {
        // Same as the native icons: no background at all
        container = [[UIView alloc] initWithFrame:CGRectMake(0.0, 0.0, size, size)];
        container.backgroundColor = [UIColor clearColor];
    } else {
        UIVisualEffect *effect = nil;
        BOOL glass = NO;
        if (style == YTLPBarStyleGlass) {
            // Liquid Glass (iOS 26+). Looked up at runtime: the build SDK predates it.
            id candidate = ((id (*)(id, SEL, NSInteger))objc_msgSend)(NSClassFromString(@"UIGlassEffect"), sel_getUid("effectWithStyle:"), 0);   // 0 = regular
            if ([candidate isKindOfClass:[UIVisualEffect class]]) {
                @try { [candidate setValue:@YES forKey:@"interactive"]; } @catch (__unused NSException *e) {}
                effect = candidate;
                glass = YES;
            }
        }
        if (!effect) effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];

        UIVisualEffectView *effectView = [[UIVisualEffectView alloc] initWithEffect:effect];
        effectView.frame = CGRectMake(0.0, 0.0, size, size);

        BOOL capsule = NO;
        Class cornerClass = NSClassFromString(@"UICornerConfiguration");
        SEL capsuleSel = sel_getUid("capsuleConfiguration");
        if (glass && cornerClass && [cornerClass respondsToSelector:capsuleSel]) {
            id configuration = ((id (*)(id, SEL))objc_msgSend)(cornerClass, capsuleSel);
            @try { [effectView setValue:configuration forKey:@"cornerConfiguration"]; capsule = (configuration != nil); } @catch (__unused NSException *e) {}
        }
        if (!capsule) {
            effectView.layer.cornerRadius = size / 2.0;
            effectView.layer.cornerCurve = kCACornerCurveContinuous;
            effectView.clipsToBounds = YES;
        }
        if (!glass) {
            // Without glass: a hairline rim that adapts to light/dark
            effectView.layer.borderWidth = 0.5;
            effectView.layer.borderColor = [UIColor separatorColor].CGColor;
        }
        container = effectView;
    }
    container.tag = kYTLPTopBarTag;

    UIView *contentHost = [container isKindOfClass:[UIVisualEffectView class]] ? ((UIVisualEffectView *)container).contentView : container;
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.frame = contentHost.bounds;
    button.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    button.tintColor = [UIColor labelColor];   // follows the light/dark appearance
    // Same visual weight as the native icons: they fill about 22 x 21pt and are drawn with a ~2pt stroke
    const CGSize iconBox = CGSizeMake(23.0, 21.0);
    UIImage *icon = ytlp_fittedSymbol(@"text.line.first.and.arrowtriangle.forward", iconBox, UIImageSymbolWeightSemibold);
    if (!icon) icon = ytlp_fittedSymbol(@"list.bullet", iconBox, UIImageSymbolWeightSemibold);
    [button setImage:icon forState:UIControlStateNormal];
    button.accessibilityLabel = YTLPLocalizedString(@"Local Queue");
    [button addTarget:target action:@selector(tapped) forControlEvents:UIControlEventTouchUpInside];
    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:target action:@selector(longPressed:)];
    longPress.minimumPressDuration = 0.8;
    [button addGestureRecognizer:longPress];
    [contentHost addSubview:button];
    return container;
}

@implementation YTLPTopBarController {
    UIView *_container;          // the visible button
    UIControl *_proxy;           // invisible touch catcher, only when the button sits outside the reach of touches
    __weak UIView *_anchor;
    __weak UIView *_host;
    BOOL _siblingMode;
    YTLPBarStyle _style;
    CGFloat _pitch;
    CGFloat _size;
    CFTimeInterval _lastScan;
    CFTimeInterval _lastFound;
    CFTimeInterval _failingSince;
    BOOL _started;
    BOOL _dumped;
    BOOL _everShown;
    CFTimeInterval _fadeInUntil;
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
    [_proxy removeFromSuperview];
    _proxy = nil;
    [_container removeFromSuperview];
    _container = nil;
    _anchor = nil;
    _host = nil;
}

- (void)setHiddenAll:(BOOL)hidden {
    _container.hidden = hidden;
    _proxy.hidden = hidden;
}

- (NSString *)modeSummary {
    return [NSString stringWithFormat:@"sibling=%d proxy=%d parent=%@ host=%@", _siblingMode, _proxy != nil,
            NSStringFromClass([_anchor.superview class]), NSStringFromClass([_host class])];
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

// Diagnostics: a long press on the button copies the layout data (works whenever the button is visible)
- (void)longPressed:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan || !ytlp_diagnosticsOn()) return;
    UIWindow *window = ytlp_activeWindow();
    if (!window) return;
    ytlp_copyLayoutDump(window, _anchor, _style, _pitch, _size, @"long press", [self modeSummary]);
}

- (void)noteFailure:(UIWindow *)window {
    CFTimeInterval now = CACurrentMediaTime();
    if (_failingSince == 0) _failingSince = now;
    // Diagnostics: if the header row can't be found for a while, copy the top of the view tree once
    if (_dumped || !ytlp_diagnosticsOn() || now - _failingSince < 8.0) return;
    _dumped = YES;
    ytlp_copyLayoutDump(window, nil, _style, _pitch, _size, @"header row not found", nil);
}

- (void)tick:(CADisplayLink *)link {
    if (!ytlp_topBarEnabled()) { [self detach]; return; }

    UIWindow *window = ytlp_activeWindow();
    if (!window) { [self setHiddenAll:YES]; return; }
    // Something is presented over the app (sheet, queue, ...): the header is not reachable
    if (window.rootViewController.presentedViewController) { [self setHiddenAll:YES]; return; }
    // Landscape on iPhone: a different header (or none), keep out of the way
    if ([UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPhone
        && CGRectGetWidth(window.bounds) > CGRectGetHeight(window.bounds)) { [self setHiddenAll:YES]; return; }

    CFTimeInterval now = CACurrentMediaTime();
    UIView *anchor = _anchor;
    BOOL anchorValid = anchor && anchor.window == window && anchor.superview;
    if (!anchorValid || now - _lastScan > 1.5) {
        if (!anchorValid && now - _lastScan < 0.7) { [self setHiddenAll:YES]; return; }   // rate limit
        _lastScan = now;
        NSDictionary *found = ytlp_findNavRow(window);
        if (!found) {
            // The header is briefly gone while tabs / the player change: keep the button (hidden) for a while
            // instead of tearing it down, so it does not flicker or fade in again
            if (_container && now - _lastFound < 2.0) {
                [self setHiddenAll:YES];
            } else {
                [self detach];
            }
            [self noteFailure:window];
            return;
        }
        _lastFound = now;
        _failingSince = 0;
        anchor = found[@"view"];
        _anchor = anchor;
        _pitch = [found[@"pitch"] doubleValue];
        _size = [found[@"size"] doubleValue];

        YTLPBarStyle style = ytlp_styleForAnchor(anchor);
        if (_container && style != _style) {            // the native look changed: rebuild in the new look
            [_container removeFromSuperview];
            _container = nil;
        }
        _style = style;
    }
    [self placeNextToAnchor:anchor inWindow:window];
}

// Can the button live inside the native buttons' own parent? Only when nothing on the way up clips it away.
// There it moves, fades and is clipped exactly like the native buttons (no polling lag, no "floating").
- (BOOL)canLiveNextToButtons:(UIView *)parent host:(UIView *)host target:(CGRect)target window:(UIWindow *)window {
    if (!parent) return NO;
    for (UIView *v = parent; v; v = v.superview) {
        if (v.clipsToBounds) {
            CGRect vr = [v convertRect:v.bounds toView:window];
            if (!CGRectContainsRect(CGRectInset(vr, -1.0, -1.0), target)) return NO;
        }
        if (v == host) break;
    }
    return YES;
}

- (UIControl *)makeProxy {
    UIControl *proxy = [[UIControl alloc] init];
    proxy.tag = kYTLPTopBarTag;                                   // skipped by the row scan
    proxy.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.01];   // invisible, but still hit-testable
    proxy.isAccessibilityElement = YES;
    proxy.accessibilityLabel = YTLPLocalizedString(@"Local Queue");
    proxy.accessibilityTraits = UIAccessibilityTraitButton;
    [proxy addTarget:self action:@selector(proxyDown) forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [proxy addTarget:self action:@selector(proxyRelease) forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    [proxy addTarget:self action:@selector(proxyTapped) forControlEvents:UIControlEventTouchUpInside];
    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(longPressed:)];
    longPress.minimumPressDuration = 0.8;
    [proxy addGestureRecognizer:longPress];
    return proxy;
}

- (void)proxyDown {
    [UIView animateWithDuration:0.12 animations:^{ self->_container.transform = CGAffineTransformMakeScale(0.9, 0.9); }];
}

- (void)proxyRelease {
    [UIView animateWithDuration:0.18 animations:^{ self->_container.transform = CGAffineTransformIdentity; }];
}

- (void)proxyTapped {
    [self proxyRelease];
    [self tapped];
}

- (void)placeNextToAnchor:(UIView *)anchor inWindow:(UIWindow *)window {
    CGRect anchorRect = [anchor convertRect:anchor.bounds toView:window];
    // One step to the left of the first native button, same step as between the native buttons
    CGFloat centerX = CGRectGetMidX(anchorRect) - _pitch;
    CGRect target = CGRectMake(centerX - _size / 2.0,
                               CGRectGetMinY(anchorRect) + (CGRectGetHeight(anchorRect) - _size) / 2.0,
                               _size, _size);

    // Not enough room left of the buttons (the logo / a title lives there): do not draw over it
    if (CGRectGetMinX(target) < 120.0) { [self setHiddenAll:YES]; return; }

    // Host: the closest ancestor of the buttons that is big enough to contain our button (touch reach)
    UIView *host = _host;
    BOOL hostUsable = host && [anchor isDescendantOfView:host]
        && CGRectContainsRect(CGRectInset([host convertRect:host.bounds toView:window], -1.0, -1.0), target);
    if (!hostUsable) {
        host = nil;
        for (UIView *candidate = anchor.superview; candidate && candidate != window; candidate = candidate.superview) {
            CGRect cr = [candidate convertRect:candidate.bounds toView:window];
            if (CGRectContainsRect(CGRectInset(cr, -1.0, -1.0), target)) { host = candidate; break; }
        }
        if (!host) { [self setHiddenAll:YES]; return; }
        _host = host;
    }

    UIView *anchorParent = anchor.superview;
    BOOL sibling = [self canLiveNextToButtons:anchorParent host:host target:target window:window];
    UIView *visualParent = sibling ? anchorParent : host;
    BOOL needProxy = sibling && anchorParent != host;

    BOOL created = NO;
    if (!_container) {
        _container = ytlp_makeButtonContainer(_size, _style, self);
        _container.alpha = 0.0;
        created = YES;
    }
    if (_container.superview != visualParent) {
        [_container removeFromSuperview];
        [visualParent addSubview:_container];
    } else if (visualParent.subviews.lastObject != _container) {
        [visualParent bringSubviewToFront:_container];
    }
    _siblingMode = sibling;

    // Geometry. Next to the native buttons: relative to the first one, so the two always move together.
    CGPoint center;
    if (sibling) {
        CGPoint anchorCenter = anchor.center;                          // in the parent's coordinates
        center = CGPointMake(anchorCenter.x - _pitch, anchorCenter.y);
    } else {
        CGRect frame = [host convertRect:target fromView:window];
        center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
    }
    if (!CGPointEqualToPoint(_container.center, center)) _container.center = center;
    if (!CGSizeEqualToSize(_container.bounds.size, CGSizeMake(_size, _size))) {
        _container.bounds = CGRectMake(0.0, 0.0, _size, _size);
    }
    if (_container.layer.cornerRadius > 0.0) _container.layer.cornerRadius = _size / 2.0;

    // How much of the button is actually visible on screen (clipping by ancestors, window edge)
    CGRect onScreen = [visualParent convertRect:_container.frame toView:window];
    CGRect visible = onScreen;
    for (UIView *v = visualParent; v && !CGRectIsNull(visible); v = v.superview) {
        if (v.clipsToBounds) visible = CGRectIntersection(visible, [v convertRect:v.bounds toView:window]);
    }
    if (!CGRectIsNull(visible)) visible = CGRectIntersection(visible, window.bounds);
    CGFloat area = CGRectGetWidth(onScreen) * CGRectGetHeight(onScreen);
    CGFloat fraction = (CGRectIsNull(visible) || area < 1.0) ? 0.0 : (CGRectGetWidth(visible) * CGRectGetHeight(visible)) / area;

    // Visibility chain of the native buttons (model values)
    CGFloat chainAlpha = 1.0;
    BOOL chainHidden = NO;
    for (UIView *v = anchor; v && v != window; v = v.superview) {
        chainAlpha *= v.alpha;
        if (v.hidden) chainHidden = YES;
    }

    // Opacity. Next to the native buttons alpha / hiding / clipping come from the shared parent chain, exactly like
    // theirs. Hosted higher up, the native fade is imitated by hand.
    CGFloat targetAlpha = 1.0;
    BOOL hideContainer = NO;
    if (!sibling) {
        CGFloat toHost = 1.0;
        for (UIView *v = anchor; v && v != host; v = v.superview) {
            toHost *= v.alpha;
            if (v.hidden) hideContainer = YES;
        }
        targetAlpha = toHost * fraction;
    }
    _container.hidden = hideContainer;

    CFTimeInterval now = CACurrentMediaTime();
    if (created) {
        if (!_everShown) {
            _everShown = YES;
            _fadeInUntil = now + 0.25;
            _container.alpha = 0.0;
            [UIView animateWithDuration:0.2 animations:^{ self->_container.alpha = targetAlpha; }];   // first appearance only
        } else {
            _container.alpha = targetAlpha;                                                             // re-created: no fade
        }
    } else if (now >= _fadeInUntil && fabs(_container.alpha - targetAlpha) > 0.01) {
        _container.alpha = targetAlpha;
    }

    // Touches. Outside the parent's bounds the button cannot be hit, so an invisible catcher sits in the host.
    if (needProxy) {
        if (!_proxy) _proxy = [self makeProxy];
        if (_proxy.superview != host) {
            [_proxy removeFromSuperview];
            [host addSubview:_proxy];
        } else if (host.subviews.lastObject != _proxy) {
            [host bringSubviewToFront:_proxy];
        }
        CGRect proxyFrame = [host convertRect:onScreen fromView:window];
        if (!CGRectEqualToRect(_proxy.frame, proxyFrame)) _proxy.frame = proxyFrame;
        _proxy.hidden = NO;
        _proxy.userInteractionEnabled = !chainHidden && chainAlpha > 0.4 && fraction > 0.7;
    } else if (_proxy) {
        [_proxy removeFromSuperview];
        _proxy = nil;
    }
}

@end

void YTLPTopBarButtonStart(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [[YTLPTopBarController shared] start];
    });
}