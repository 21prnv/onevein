// The full-screen view that runs the app. It started as BloodViewController.m from Blood's `pkg/ui`
// (MIT, see THIRD-PARTY-NOTICES.md). OneVein's version hands every touch to Blood as it is, and
// `vein.Touch` decides what is a tap, a scroll or a glide.
#import "OneVeinController.h"
#import "BloodApp.h"
#import "../mac/box.h"
#import "mac/ui_abi.h"
#import <QuartzCore/CAMetalLayer.h>
#ifdef ONEVEIN_LIVE
#include <dlfcn.h>
// With `onevein run`, the app's own code is in a library, so that a new version can take its place.
extern NSString *onevein_newest(void);
static struct {
    __typeof__(&blood_ios_open) open;
    __typeof__(&blood_ios_close) close;
    __typeof__(&blood_ios_event) event;
    __typeof__(&blood_ios_snapshot) snapshot;
    __typeof__(&blood_last_trap_code) trap_code;
    __typeof__(&blood_last_trap_msg) trap_msg;
} code;
static BOOL loadCode(void) {
    void *library = dlopen(onevein_newest().fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    if (!library) { NSLog(@"OneVein: %s", dlerror()); return NO; }
    code.open = dlsym(library, "blood_ios_open");
    code.close = dlsym(library, "blood_ios_close");
    code.event = dlsym(library, "blood_ios_event");
    code.snapshot = dlsym(library, "blood_ios_snapshot");
    code.trap_code = dlsym(library, "blood_last_trap_code");
    code.trap_msg = dlsym(library, "blood_last_trap_msg");
    return code.open && code.close && code.event && code.snapshot && code.trap_code && code.trap_msg;
}
#define blood_ios_open code.open
#define blood_ios_close code.close
#define blood_ios_event code.event
#define blood_ios_snapshot code.snapshot
#define blood_last_trap_code code.trap_code
#define blood_last_trap_msg code.trap_msg
#endif

// HostEvent on the wire: points in sixteenths, time in monotonic ns.
enum { Tick = 1, Resize, Move, Down, Up, Scroll, Key };
// ui.ios.EV_SELECT: UTF-16 selection ends in a and b.
enum { Select = 256 };
// vein.FINGER: the pointer is a finger.
enum { Finger = 0x40000000 };
// EV_EDGES in main.blood. mods is 1 while the keyboard is open.
enum { Edges = 257 };
// In device.m: tells the app that the phone changed between light and dark.
extern void onevein_look_changed(void);
// Bit 3 (8) is reserved for host key-handled replies.
enum { WantsFrame = 1, WantsKeyboard = 2, Snapshot = 4 };

@interface BloodSurface : UIView <UITextFieldDelegate, OneVeinHome>
@property(nonatomic) uint64_t handle;
@property(nonatomic) uint64_t field, mirrored;
@property(nonatomic, copy) NSString *fieldText;
@property(nonatomic) NSRange fieldSelection;
@property(nonatomic) UiMetal *renderer;
@property(nonatomic) NSURL *snapshotURL;
@property(nonatomic) CADisplayLink *link;
@property(nonatomic) UITextField *input;
@property(nonatomic) NSUInteger editorBytes;
@property(nonatomic) uint32_t purpose;
@property(nonatomic) NSDictionary<NSNumber *, UIAccessibilityElement *> *elements;
@property(nonatomic, weak) UITouch *finger;
@property(nonatomic) BOOL wantsKeyboard, mirroring, suspended, retry, inFlight;
@property(nonatomic) CGSize size;
@property(nonatomic) CGFloat scale;
// Its top is where the keyboard starts, also while the keyboard slides.
@property(nonatomic) UIView *ruler;
// How much the keyboard covers in the frame on screen, and whether it is sliding.
@property(nonatomic) CGFloat covered;
@property(nonatomic) BOOL sliding;
- (BOOL)send:(uint32_t)kind mods:(uint32_t)mods a:(int32_t)a b:(int32_t)b text:(NSData *)text;
- (void)shut;
@end

@interface BloodElement : UIAccessibilityElement
@property(nonatomic) uint64_t node;
@end

static UIAccessibilityTraits a11yTraitsForNode(const UiA11yNode *node) {
    UIAccessibilityTraits traits = UIAccessibilityTraitStaticText;
    if (node->role == UI_A11Y_ROLE_BUTTON || node->role == UI_A11Y_ROLE_SWITCH) {
        traits = UIAccessibilityTraitButton;
        if (node->role == UI_A11Y_ROLE_SWITCH) {
            if (@available(iOS 17.0, *)) {
                traits |= UIAccessibilityTraitToggleButton;
            }
        }
    }
    if (node->flags & UI_A11Y_FLAG_DISABLED) traits |= UIAccessibilityTraitNotEnabled;
    if (node->flags & (UI_A11Y_FLAG_SELECTED | UI_A11Y_FLAG_CHECKED)) traits |= UIAccessibilityTraitSelected;
    return traits;
}

@implementation BloodElement
- (BOOL)accessibilityActivate {
    if (!(self.accessibilityTraits & UIAccessibilityTraitButton) ||
        (self.accessibilityTraits & UIAccessibilityTraitNotEnabled)) return NO;
    BloodSurface *surface = self.accessibilityContainer;
    if (surface.elements[@(_node)] != self) return NO;
    return [surface send:UI_EV_A11Y_ACTION mods:UI_A11Y_ACT_PRESS a:(int32_t)_node b:(int32_t)(_node >> 32) text:nil];
}
@end

// Active synchronous borrows keyed by Blood handle (main thread only).
// Never interpret a Blood integer as a native pointer.
static NSMapTable<NSNumber *, BloodSurface *> *activeSurfaces(void) {
    static NSMapTable<NSNumber *, BloodSurface *> *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        table = [NSMapTable strongToWeakObjectsMapTable];
    });
    return table;
}

static BloodSurface *surface(uint64_t h) {
    if (!h || !NSThread.isMainThread) return nil;
    BloodSurface *s = [activeSurfaces() objectForKey:@(h)];
    return s && s.inFlight && s.handle == h ? s : nil;
}

float blood_ui_measure_text(uint64_t h, const uint8_t *p, uint64_t n, float pt, uint64_t weight,
                            const uint8_t *family, uint64_t len) {
    return ui_metal_measure_text(surface(h).renderer, p, n, pt, (uint32_t)weight, family, len);
}

uint64_t blood_ui_font_metrics(uint64_t h, float size_pt, uint64_t face, float *out, uint64_t out_cap) {
    BloodSurface *s = surface(h);
    if (!s || !s.renderer || !out || out_cap < 4u || face > UINT32_MAX) return 0;
    float m[4] = { 0 };
    if (!ui_metal_font_metrics(s.renderer, size_pt, (uint32_t)face, m)) return 0;
    memcpy(out, m, sizeof m);
    return 4;
}

/// Gives a picture to the renderer. `image` is 0 for a new one. Returns what the renderer calls it.
uint64_t blood_ui_image(uint64_t h, uint64_t image, const uint8_t *rgba, uint64_t length, uint64_t wide, uint64_t high) {
    BloodSurface *s = surface(h);
    if (!s || !s.renderer || (image | wide | high) > UINT32_MAX) return 0;
    return ui_metal_upload_image(s.renderer, (uint32_t)image, rgba, length, (uint32_t)wide, (uint32_t)high);
}

uint64_t blood_ui_image_release(uint64_t h, uint64_t image) {
    BloodSurface *s = surface(h);
    if (!s || !s.renderer || image > UINT32_MAX) return 0;
    ui_metal_release_image(s.renderer, (uint32_t)image);
    return 1;
}

uint64_t blood_ui_toggle_fullscreen(uint64_t h) { (void)h; return 0; }

uint64_t blood_ui_present_frame(uint64_t h, const QuadInst *q, uint64_t nq, const TriInst *tri, uint64_t nt,
    const IconRun *icons, uint64_t ni, const TextRun *runs, uint64_t nr, const uint8_t *bytes, uint64_t nb,
    const StrokeInst *lines, uint64_t nl, const ImageInst *images, uint64_t nm, const ClipRect *clips, uint64_t nc,
    uint64_t flags, uint64_t sidebar) {
    BloodSurface *s = surface(h);
    // Accept known PresentArgs.flags bits: active (0x1), frame kind (0x6), offscreen (0x8), sync tx (0x10).
    const uint64_t known_flags = 1uLL | 6uLL | (uint64_t)UI_PRESENT_OFFSCREEN | (uint64_t)UI_PRESENT_SYNC_TX;
    if (!s || (flags & ~known_flags) != 0uLL || sidebar || (nq | nt | ni | nr | nl | nc) > UINT32_MAX) return 0;
    bool offscreen = (flags & UI_PRESENT_OFFSCREEN) != 0uLL;
    bool sync_tx = ((flags & UI_PRESENT_SYNC_TX) != 0uLL) && [NSThread isMainThread];
    // Extend a solid root behind the safe area, using the same linear sRGB as Metal.
    if (!offscreen && nq && q[0].fill[3] == 1 && q[0].rect[2] >= s.size.width && q[0].rect[3] >= s.size.height - s.covered) {
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceLinearSRGB);
        CGFloat rgba[] = {q[0].fill[0], q[0].fill[1], q[0].fill[2], 1};
        CGColorRef color = CGColorCreate(space, rgba);
        s.superview.backgroundColor = [UIColor colorWithCGColor:color];
        CGColorRelease(color);
        CGColorSpaceRelease(space);
    }
    uint64_t dropped = ui_metal_dropped_frames(s.renderer);
    uint64_t us = ui_metal_render_frame(s.renderer, q, (uint32_t)nq, tri, (uint32_t)nt, icons, (uint32_t)ni,
        runs, (uint32_t)nr, bytes, nb, lines, (uint32_t)nl, images, (uint32_t)nm, clips, (uint32_t)nc,
        0, (sync_tx ? UI_METAL_FRAME_SYNC : 0u) | (offscreen ? UI_METAL_FRAME_OFFSCREEN : 0u));
    if (sync_tx) ui_metal_trace_sync_tx(s.renderer, 8u, false, 0uLL);
    s.retry = ui_metal_dropped_frames(s.renderer) != dropped;
    return us;
}

static NSString *span(const uint8_t *p, uint64_t n, uint32_t start, uint32_t size) {
    if (!size || start > n || size > n - start) return nil;
    return [[NSString alloc] initWithBytes:p + start length:size encoding:NSUTF8StringEncoding];
}

uint64_t blood_ui_a11y_update(uint64_t h, const UiA11yNode *nodes, uint64_t count,
    const uint64_t *removed, uint64_t removedCount, const uint8_t *p, uint64_t n, uint64_t focus, uint64_t focusChanged) {
    (void)removed; (void)focus; (void)focusChanged;
    BloodSurface *s = surface(h);
    // ui.ios.Surface.frame submits the full clipped visible() snapshot, so removed IDs are already absent from nodes.
    if (!s || count > UINT32_MAX || (count && !nodes) || (removedCount && !removed) || (n && !p)) return 0;
    // Focused single-line editor sync: a lone zero-area TextField pushed after visible(), never exposed to VoiceOver.
    BOOL editor = count == 1 && nodes[0].role == UI_A11Y_ROLE_TEXT_FIELD && nodes[0].w == 0.0f && nodes[0].h == 0.0f;
    if (editor) {
        s.field = nodes[0].id;
        s.fieldText = nodes[0].value_len ? (span(p, n, nodes[0].value_at, nodes[0].value_len) ?: @"") : @"";
        uint32_t lo = nodes[0].pos_in_set;
        uint32_t hi = nodes[0].set_size >= lo ? nodes[0].set_size : lo;
        s.fieldSelection = NSMakeRange(lo, hi - lo);
        return 1;
    }
    s.field = 0;
    s.fieldText = nil;
    s.fieldSelection = NSMakeRange(0, 0);
    NSArray *prevOrdered = s.accessibilityElements;
    BOOL layoutChanged = (prevOrdered == nil && count > 0) || (prevOrdered.count != count);
    NSMutableArray *ordered = [NSMutableArray arrayWithCapacity:(NSUInteger)count];
    NSMutableDictionary *next = [NSMutableDictionary dictionaryWithCapacity:(NSUInteger)count];
    for (uint64_t i = 0; i < count; i++) {
        const UiA11yNode *node = &nodes[i];
        NSNumber *key = @(node->id);
        BloodElement *existing = (BloodElement *)s.elements[key];
        BloodElement *e = existing ?: [[BloodElement alloc] initWithAccessibilityContainer:s];
        CGRect frame = CGRectMake(node->x, node->y, node->w, node->h);
        if (!layoutChanged && (!existing || prevOrdered[(NSUInteger)i] != e ||
            !CGRectEqualToRect(e.accessibilityFrameInContainerSpace, frame))) {
            layoutChanged = YES;
        }
        e.node = node->id;
        e.accessibilityLabel = span(p, n, node->label_at, node->label_len);
        e.accessibilityValue = span(p, n, node->value_at, node->value_len);
        e.accessibilityTraits = a11yTraitsForNode(node);
        e.accessibilityFrameInContainerSpace = frame;
        next[key] = e;
        [ordered addObject:e];
    }
    s.elements = next;
    s.accessibilityElements = ordered;
    if (layoutChanged) {
        UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, nil);
    }
    return 1;
}

uint64_t blood_ui_a11y_announce(uint64_t h, const uint8_t *p, uint64_t n, uint64_t polite) {
    BloodSurface *s = surface(h);
    if (!s || !p || !n || n > UINT32_MAX) return 0;
    NSString *msg = span(p, n, 0, (uint32_t)n);
    if (!msg.length) return 0;
    NSAttributedString *attr = [[NSAttributedString alloc]
        initWithString:msg
            attributes:@{UIAccessibilitySpeechAttributeQueueAnnouncement: @(polite != 0)}];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, attr);
    return 1;
}

uint64_t blood_ui_set_ime_cursor(uint64_t h, const UiImeCursor *cursor, uint64_t count) {
    BloodSurface *s = surface(h);
    if (!s || count != 1 || !cursor) return 0;
    if (cursor->active) {
        uint32_t lo = cursor->sel_start;
        uint32_t hi = cursor->sel_end >= lo ? cursor->sel_end : lo;
        s.fieldSelection = NSMakeRange(lo, hi - lo);
    }
    return 1;
}

static int32_t fixed(CGFloat x) { return (int32_t)lrint(x * 16); }

@implementation BloodSurface
+ (Class)layerClass { return CAMetalLayer.class; }
- (BOOL)canBecomeFirstResponder { return YES; }

- (instancetype)initWithFrame:(CGRect)frame {
    if (!(self = [super initWithFrame:frame])) return nil;
    // Only the system input session lives here. Blood paints the entire field.
    _input = [[UITextField alloc] initWithFrame:CGRectZero];
    _input.autocorrectionType = UITextAutocorrectionTypeNo;
    _input.isAccessibilityElement = NO;
    _input.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    _input.returnKeyType = UIReturnKeyDone;
    _input.delegate = self;
    [self addSubview:_input];
    [self addGestureRecognizer:[[UIHoverGestureRecognizer alloc] initWithTarget:self action:@selector(hover:)]];
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserver:self selector:@selector(edited:) name:UITextFieldTextDidChangeNotification object:_input];
    [nc addObserver:self selector:@selector(suspend:) name:UIApplicationWillResignActiveNotification object:nil];
    [nc addObserver:self selector:@selector(resume:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [nc addObserver:self selector:@selector(wake:) name:@"OneVeinWake" object:nil];
    [nc addObserver:self selector:@selector(slide:) name:UIKeyboardWillChangeFrameNotification object:nil];
    return self;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    [_link invalidate];
    _link = nil;
    if (!self.window) { [self suspend:nil]; return; }
    onevein_home = self;
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
    _link.paused = YES;
    // Without this, iPhones with a 120 Hz screen draw 60 frames a second.
    NSInteger fastest = UIScreen.mainScreen.maximumFramesPerSecond;
    _link.preferredFrameRateRange = CAFrameRateRangeMake(MIN(80, fastest), fastest, fastest);
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    [self resume:nil];
}

- (void)dealloc { [self shut]; }

// Ends the app. What it drew last stays on screen for as long as the view does.
- (void)shut {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [self suspend:nil];
    if (_handle) blood_ios_close(_handle);
    if (_renderer) ui_metal_destroy(_renderer);
    _handle = 0;
    _renderer = NULL;
}

- (void)suspend:(NSNotification *)notification {
    (void)notification;
    _finger = nil;
    _suspended = YES;
    _link.paused = YES;
}

- (void)resume:(NSNotification *)notification {
    (void)notification;
    _suspended = NO;
    _size = CGSizeZero;
    [self setNeedsLayout];
}

// How much of the view is under the keyboard, in this frame of its slide or at the end of it.
- (CGFloat)coveredBy:(CALayer *)ruler {
    return ruler ? MAX(0, self.bounds.size.height - ruler.frame.origin.y) : 0;
}
// Tells the app how much the status bar and the line at the bottom cover, and whether the keyboard is open.
- (void)sendEdges {
    UIEdgeInsets safe = self.safeAreaInsets;
    [self send:Edges mods:[self coveredBy:_ruler.layer] > 1 ? 1 : 0 a:fixed(safe.top) b:fixed(MAX(0, safe.bottom - _covered)) text:nil];
}
// The app gets the part of the view above the keyboard.
- (void)sendSize {
    [self sendEdges];
    [self send:Resize mods:0 a:fixed(_size.width) b:fixed(_size.height - _covered) text:nil];
}
- (void)slide:(NSNotification *)notification {
    (void)notification;
    _sliding = YES;
    _link.paused = NO;
}
- (void)safeAreaInsetsDidChange {
    [super safeAreaInsetsDidChange];
    [self sendEdges];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = CGSizeMake(floor(self.bounds.size.width), floor(self.bounds.size.height));
    CGFloat scale = self.window.screen.scale;
    if (_suspended || !self.window || size.width < 1 || size.height < 1 || scale <= 0) return;
    if (_handle && _renderer && CGSizeEqualToSize(_size, size) && _scale == scale) return;
    _finger = nil;
    if (!_handle) {
        NSData *data = [NSData dataWithContentsOfURL:_snapshotURL];
        _handle = blood_ios_open(data.bytes, data.length);
        if (!_handle) { NSLog(@"Cannot open Blood snapshot: %s", blood_last_trap_msg()); return; }
    }
    if (!_renderer) {
        _renderer = ui_metal_create((__bridge void *)self.layer, size.width, size.height, scale, false);
        if (!_renderer) { NSLog(@"Cannot initialize Metal"); return; }
    } else {
        ui_metal_resize(_renderer, size.width, size.height, scale);
    }
    _size = size;
    _scale = scale;
    if (!_sliding) _covered = [self coveredBy:_ruler.layer];
    [self sendSize];
}

// The app has messages to read. If it can not read them now, it does when it draws again.
- (void)wake:(NSNotification *)notification {
    (void)notification;
    [self tick:nil];
}

- (void)tick:(CADisplayLink *)link {
    (void)link;
    if (_sliding) {
        CALayer *now = _ruler.layer.presentationLayer;
        CGFloat covered = [self coveredBy:now ?: _ruler.layer];
        // The slide is over when the ruler is where it should end up, and has no animation left.
        _sliding = now && _ruler.layer.animationKeys.count > 0;
        if (!_sliding) covered = [self coveredBy:_ruler.layer];
        if (covered != _covered) {
            _covered = covered;
            [self sendSize];
            return;
        }
    }
    [self send:_retry ? Resize : Tick mods:0 a:fixed(_size.width) b:fixed(_size.height - _covered) text:nil];
}

- (NSRange)selection {
    NSString *current = _input.text ?: @"";
    UITextRange *r = _input.selectedTextRange;
    if (!r) return NSMakeRange(current.length, 0);
    NSInteger start = [_input offsetFromPosition:_input.beginningOfDocument toPosition:r.start];
    NSInteger len = [_input offsetFromPosition:r.start toPosition:r.end];
    if (start < 0) start = 0;
    if (len < 0) len = 0;
    NSUInteger uStart = MIN((NSUInteger)start, current.length);
    NSUInteger uLen = MIN((NSUInteger)len, current.length - uStart);
    return NSMakeRange(uStart, uLen);
}

// Mirrors Blood's focused field text and selection into the hidden UITextField.
- (void)mirror:(BOOL)edited {
    if (!_fieldText) return;
    BOOL switched = _mirrored != _field;
    if (!switched && _input.markedTextRange) return;
    NSString *current = _input.text ?: @"";
    NSRange at = _fieldSelection;
    if (edited && !switched) {
        // Keep UIKit's caret after an edit; if the app filtered the text, preserve distance from the end.
        at = [self selection];
        if (![current isEqualToString:_fieldText]) {
            NSUInteger tail = current.length >= NSMaxRange(at) ? current.length - NSMaxRange(at) : 0;
            at = NSMakeRange(_fieldText.length > tail ? _fieldText.length - tail : 0, 0);
        }
    }
    BOOL replaced = switched || ![current isEqualToString:_fieldText];
    if (replaced) _input.text = _fieldText;
    _mirrored = _field;
    NSUInteger n = _fieldText.length;
    NSUInteger start = MIN(at.location, n);
    NSUInteger end = MIN(NSMaxRange(at), n);
    NSRange clamped = NSMakeRange(start, end >= start ? end - start : 0);
    if (!replaced && NSEqualRanges(clamped, [self selection])) return;
    UITextPosition *a = [_input positionFromPosition:_input.beginningOfDocument offset:(NSInteger)clamped.location];
    UITextPosition *b = [_input positionFromPosition:_input.beginningOfDocument offset:(NSInteger)NSMaxRange(clamped)];
    if (a && b) _input.selectedTextRange = [_input textRangeFromPosition:a toPosition:b];
}

// Picks the keyboard for a field. `purpose` is `vein.code` in field.blood.
- (void)prepare:(uint32_t)purpose {
    if (purpose == _purpose) return;
    _purpose = purpose;
    // In the order of vein.Purpose and vein.Enter.
    const UIKeyboardType types[] = { UIKeyboardTypeDefault, UIKeyboardTypeEmailAddress, UIKeyboardTypeDecimalPad, UIKeyboardTypeURL, UIKeyboardTypeDefault };
    const UIReturnKeyType enters[] = { UIReturnKeyDone, UIReturnKeyNext, UIReturnKeySearch, UIReturnKeySend, UIReturnKeyGo };
    uint32_t type = MIN(purpose & 7, 4), enter = MIN(purpose >> 4, 4);
    BOOL mirroring = _mirroring;
    _mirroring = YES;
    _input.keyboardType = types[type];
    _input.returnKeyType = enters[enter];
    _input.secureTextEntry = type == 4;
    _input.autocapitalizationType = type == 0 ? UITextAutocapitalizationTypeSentences : UITextAutocapitalizationTypeNone;
    _input.textContentType = type == 1 ? UITextContentTypeEmailAddress : type == 3 ? UITextContentTypeURL : type == 4 ? UITextContentTypePassword : nil;
    if (_input.isFirstResponder) [_input reloadInputViews];
    _mirroring = mirroring;
}

// Defers opening/closing the software keyboard while a touch is active so
// a new size never cancels an in-flight button press or drag.
- (void)syncKeyboard:(BOOL)edited {
    if (_wantsKeyboard) {
        _mirroring = YES;
        if (_input.isFirstResponder) {
            [self mirror:edited];
        } else if (!_finger) {
            [self mirror:NO];
            if ([_input becomeFirstResponder]) [self mirror:NO];
        }
        _mirroring = NO;
    } else if (!_finger && (_input.isFirstResponder || _input.hasText || _mirrored)) {
        _mirroring = YES;
        if (_input.isFirstResponder) [_input resignFirstResponder];
        _input.text = @"";
        _mirrored = 0;
        _mirroring = NO;
    }
}

- (BOOL)send:(uint32_t)kind mods:(uint32_t)mods a:(int32_t)a b:(int32_t)b text:(NSData *)text {
    return [self send:kind mods:mods a:a b:b text:text at:0];
}
// `at` is when it happened, in seconds since the phone started. 0 means now.
- (BOOL)send:(uint32_t)kind mods:(uint32_t)mods a:(int32_t)a b:(int32_t)b text:(NSData *)text at:(NSTimeInterval)at {
    if (_suspended || !_renderer || !_handle || _inFlight || !NSThread.isMainThread) return NO;
    uint64_t handle = _handle;
    NSNumber *key = @(handle);
    NSMapTable<NSNumber *, BloodSurface *> *active = activeSurfaces();
    if ([active objectForKey:key]) return NO;
    _inFlight = YES;
    [active setObject:self forKey:key];
    uint32_t requests = blood_ios_event(handle, kind, mods, a, b, (uint64_t)((at ?: CACurrentMediaTime()) * 1e9),
                                        UIAccessibilityIsReduceMotionEnabled(), text.bytes, text.length);
    if ([active objectForKey:key] == self) [active removeObjectForKey:key];
    _inFlight = NO;
    if (blood_last_trap_code()) { NSLog(@"Blood frame failed: %s", blood_last_trap_msg()); _link.paused = YES; return NO; }
    _link.paused = !_retry && !_sliding && !(requests & WantsFrame);
    if (requests & Snapshot) {
        NSMutableData *data = [NSMutableData dataWithLength:8192];
        uint64_t n = blood_ios_snapshot(_handle, data.mutableBytes, data.length);
        if (n > data.length) {
            data.length = n;
            n = blood_ios_snapshot(_handle, data.mutableBytes, data.length);
        }
        NSError *error = nil;
        if (n && n <= data.length) data.length = n;
        if (!n || n > data.length || ![data writeToURL:_snapshotURL options:NSDataWritingAtomic error:&error])
            NSLog(@"Cannot save Blood snapshot: %@", error);
    }
    // From `Live.wants` in main.blood.
    _editorBytes = requests >> 16;
    _wantsKeyboard = (requests & WantsKeyboard) != 0;
    if (_wantsKeyboard) [self prepare:(requests >> 8) & 0xff];
    [self syncKeyboard:kind == UI_EV_COMMIT || kind == UI_EV_PREEDIT];
    return YES;
}

- (void)point:(uint32_t)kind at:(CGPoint)p {
    [self send:kind mods:0 a:fixed(p.x) b:fixed(p.y) text:nil];
}
- (void)hover:(UIHoverGestureRecognizer *)recognizer {
    if (!_finger) [self point:Move at:recognizer.state == UIGestureRecognizerStateEnded ? CGPointMake(-1, -1) : [recognizer locationInView:self]];
}
- (void)finger:(uint32_t)kind {
    CGPoint p = [_finger locationInView:self];
    // The time of the touch itself, because iOS can deliver several at once after a slow frame.
    [self send:kind mods:Finger a:fixed(p.x) b:fixed(p.y) text:nil at:_finger.timestamp];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    if (_finger) return;
    _finger = touches.anyObject;
    [self finger:Down];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    if (_finger && [touches containsObject:_finger]) [self finger:Move];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    if (!_finger || ![touches containsObject:_finger]) return;
    [self finger:Move];
    [self finger:Up];
    [self letGo];
}
- (BOOL)held { return _finger != nil; }
// What waited for the finger happens now, in an order that keeps the keyboard open if it can.
- (void)letGo {
    _finger = nil;
    onevein_box_take();
    [self syncKeyboard:NO];
    onevein_box_leave();
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    (void)event;
    if (!_finger || (touches && ![touches containsObject:_finger])) return;
    [self letGo];
    [self point:UI_EV_BLUR at:CGPointZero];
}
- (BOOL)accessibilityScroll:(UIAccessibilityScrollDirection)direction {
    if (direction != UIAccessibilityScrollDirectionDown && direction != UIAccessibilityScrollDirectionUp) return NO;
    [self point:Move at:CGPointMake(_size.width / 2, _size.height / 2)];
    CGFloat delta = _size.height / 3 * (direction == UIAccessibilityScrollDirectionDown ? -1 : 1);
    [self send:Scroll mods:0 a:0 b:fixed(delta) text:nil];
    UIAccessibilityPostNotification(UIAccessibilityPageScrolledNotification, nil);
    return YES;
}
- (void)textFieldDidChangeSelection:(UITextField *)field {
    if (_mirroring || _inFlight || !_wantsKeyboard || _mirrored != _field || !_fieldText || field.markedTextRange) return;
    NSString *current = field.text ?: @"";
    if (![current isEqualToString:_fieldText]) return;
    NSRange r = [self selection];
    if (!NSEqualRanges(r, _fieldSelection)) {
        _fieldSelection = r;
        [self send:Select mods:0 a:(int32_t)r.location b:(int32_t)NSMaxRange(r) text:nil];
    }
}
- (void)edited:(NSNotification *)notification {
    (void)notification;
    if (_mirroring || !_wantsKeyboard) return;
    NSString *now = _input.text ?: @"";
    NSUInteger caret = [[now substringToIndex:NSMaxRange([self selection])] lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    [self send:_input.markedTextRange ? UI_EV_PREEDIT : UI_EV_COMMIT mods:0 a:(int32_t)caret b:0 text:[now dataUsingEncoding:NSUTF8StringEncoding]];
    [self textFieldDidChangeSelection:_input];
}
- (BOOL)textField:(UITextField *)field shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)replacement {
    NSString *current = field.text ?: @"";
    if (NSMaxRange(range) > current.length) return NO;
    NSString *value = [current stringByReplacingCharactersInRange:range withString:replacement];
    NSUInteger oldBytes = [current lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    NSUInteger newBytes = [value lengthOfBytesUsingEncoding:NSUTF8StringEncoding];
    return (newBytes <= _editorBytes || newBytes < oldBytes) &&
           [value rangeOfCharacterFromSet:NSCharacterSet.newlineCharacterSet].location == NSNotFound;
}
- (BOOL)textFieldShouldReturn:(UITextField *)field {
    if (!field.markedTextRange) [self send:Key mods:0 a:UI_KEY_ENTER b:0 text:nil];
    return NO;
}
- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    UIKey *key = presses.anyObject.key;
    // In a field, Enter comes through `textFieldShouldReturn:`. Here it would overtake letters that were
    // typed before it. The text box for several lines passes its keys on, and starts a new line itself.
    BOOL enter = key.keyCode == UIKeyboardHIDUsageKeyboardReturnOrEnter && !_input.isFirstResponder && !onevein_box_types();
    if (key && (key.keyCode == UIKeyboardHIDUsageKeyboardEscape || key.keyCode == UIKeyboardHIDUsageKeyboardTab || enter)) {
        int code = key.keyCode == UIKeyboardHIDUsageKeyboardEscape ? UI_KEY_ESCAPE :
            key.keyCode == UIKeyboardHIDUsageKeyboardTab ? UI_KEY_TAB : UI_KEY_ENTER;
        [self send:Key mods:key.modifierFlags & UIKeyModifierShift ? 2 : 0 a:code b:0 text:nil];
    } else [super pressesBegan:presses withEvent:event];
}
@end

@implementation OneVeinController {
    NSURL *_url;
    BloodSurface *_surface;
    BOOL _light;
}
- (instancetype)initWithSnapshotURL:(NSURL *)url {
    if ((self = [super initWithNibName:nil bundle:nil])) _url = url;
    return self;
}
- (UIStatusBarStyle)preferredStatusBarStyle {
    return _light ? UIStatusBarStyleDarkContent : UIStatusBarStyleLightContent;
}
// The app went light or dark, so the status bar and the keyboard do too.
- (void)look:(NSNotification *)notification {
    _light = [notification.object isEqual:@"light"];
    _surface.input.keyboardAppearance = _light ? UIKeyboardAppearanceLight : UIKeyboardAppearanceDark;
    [self setNeedsStatusBarAppearanceUpdate];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    [self registerForTraitChanges:@[UITraitUserInterfaceStyle.class]
                      withHandler:^(__kindof id<UITraitEnvironment> now, UITraitCollection *was) { (void)now; (void)was; onevein_look_changed(); }];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(look:) name:@"OneVeinLook" object:nil];
    // Without a keyboard, the app reaches the bottom of the screen.
    self.view.keyboardLayoutGuide.usesBottomSafeArea = NO;
#ifdef ONEVEIN_LIVE
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(renew:) name:@"OneVeinNew" object:nil];
    if (!loadCode()) return;
#endif
    [self start];
}
#ifdef ONEVEIN_LIVE
// Starts the new version over the old one, which goes when the new one has drawn.
- (void)renew:(NSNotification *)notification {
    (void)notification;
    BloodSurface *old = _surface;
    [old shut];
    if (!loadCode()) return;
    [self start];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 200 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [old.ruler removeFromSuperview];
        [old removeFromSuperview];
    });
}
#endif
- (void)start {
    BloodSurface *surface = [[BloodSurface alloc] initWithFrame:CGRectZero];
    surface.snapshotURL = _url;
    _surface = surface;
    surface.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:surface];
    UIView *ruler = [UIView new];
    ruler.userInteractionEnabled = NO;
    ruler.translatesAutoresizingMaskIntoConstraints = NO;
    surface.ruler = ruler;
    [self.view addSubview:ruler];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [surface.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [surface.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [surface.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [surface.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [ruler.topAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
        [ruler.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [ruler.widthAnchor constraintEqualToConstant:1],
        [ruler.heightAnchor constraintEqualToConstant:1]
    ]];
}
@end