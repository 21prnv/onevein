// The system's own text box over a field with several lines, on macOS and iOS.
#import "box.h"
#if TARGET_OS_IPHONE
typedef UIFont Font;
typedef UIColor Colour;
#else
#import <AppKit/AppKit.h>
typedef NSFont Font;
typedef NSColor Colour;
#endif

/// What the message "box" says: where the text is and which part of the field shows, how large the text is,
/// its colour and that of the caret, whether Enter is for the app, and where the field was clicked if it was.
typedef struct { CGRect text, seen; CGFloat size; uint32_t ink, accent; BOOL sends, clicked; CGPoint at; } Place;

/// The caret at the very left or right needs some room next to the text.
static const CGFloat SIDE = 4;

static NSString *words(NSArray<NSData *> *parts, NSUInteger i) {
    return i < parts.count ? [[NSString alloc] initWithData:parts[i] encoding:NSUTF8StringEncoding] ?: @"" : @"";
}

static Place read_place(NSString *from) {
    NSArray<NSString *> *all = [from componentsSeparatedByString:@" "];
    double n[14] = {0};
    for (NSUInteger i = 0; i < 14 && i < all.count; i++) n[i] = all[i].doubleValue;
    return (Place){ CGRectMake(n[0], n[1], n[2], n[3]), CGRectMake(n[4], n[5], n[6], n[7]), n[8], (uint32_t)n[9], (uint32_t)n[10], n[11] != 0, all.count > 12, CGPointMake(n[12], n[13]) };
}

static Colour *colour(uint32_t rgb) {
    CGFloat r = (rgb >> 16 & 255) / 255.0, g = (rgb >> 8 & 255) / 255.0, b = (rgb & 255) / 255.0;
#if TARGET_OS_IPHONE
    return [UIColor colorWithRed:r green:g blue:b alpha:1];
#else
    return [NSColor colorWithSRGBRed:r green:g blue:b alpha:1];
#endif
}

/// The text breaks into lines where the app breaks it too, and they are as far apart as Blood draws them.
static NSDictionary *look(Place p) {
    NSMutableParagraphStyle *lines = [[NSMutableParagraphStyle alloc] init];
    Font *font = [Font systemFontOfSize:p.size];
    lines.minimumLineHeight = lines.maximumLineHeight = font.ascender - font.descender + font.leading;
    lines.lineBreakStrategy = NSLineBreakStrategyNone;
    return @{ NSFontAttributeName: font, NSForegroundColorAttributeName: colour(p.ink), NSParagraphStyleAttributeName: lines };
}

/// Where the caret goes when `now` takes the place of `old`: as far from the end as it was.
static NSUInteger carry(NSUInteger caret, NSUInteger old, NSUInteger now) {
    NSUInteger tail = old > caret ? old - caret : 0;
    return now > tail ? now - tail : 0;
}

static NSString *sixteenths(CGFloat x) { return @(MAX(0, lrint(x * 16))).stringValue; }

/// The number of the field, and what the app was told last.
static NSString *field;
static NSArray *told;
static void (^say)(NSArray *);

/// Tells the app how tall the text is and where the line with the caret is, and the text if it changed.
static void report(CGFloat tall, CGFloat top, CGFloat bottom, NSString *text) {
    NSArray *now = @[@"pen", field, sixteenths(tall), sixteenths(top), sixteenths(bottom)];
    if (!text && [now isEqualToArray:told]) return;
    told = now;
    say(text ? [now arrayByAddingObject:text] : now);
}

#if TARGET_OS_IPHONE

__weak UIView<OneVeinHome> *onevein_home;

/// Drags go on to the app, so that its page moves.
@interface OneVeinPen : UITextView
@end

@implementation OneVeinPen
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    [onevein_home touchesBegan:touches withEvent:event];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesMoved:touches withEvent:event];
    [onevein_home touchesMoved:touches withEvent:event];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesEnded:touches withEvent:event];
    [onevein_home touchesEnded:touches withEvent:event];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesCancelled:touches withEvent:event];
    [onevein_home touchesCancelled:touches withEvent:event];
}
/// The Tab key goes to the next field.
- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    if (presses.anyObject.key.keyCode == UIKeyboardHIDUsageKeyboardTab) [onevein_home pressesBegan:presses withEvent:event];
    else [super pressesBegan:presses withEvent:event];
}
@end

@interface OneVeinBox : NSObject <UITextViewDelegate>
@end

static UIView *window_on;
static OneVeinPen *pen;
static OneVeinBox *box;
static BOOL waits, leaves, setting;
static Place place;

static void measure(NSString *text) {
    CGFloat tall = [pen sizeThatFits:CGSizeMake(pen.bounds.size.width, CGFLOAT_MAX)].height;
    pen.scrollEnabled = tall > pen.bounds.size.height + 1;
    CGRect caret = pen.selectedTextRange ? [pen caretRectForPosition:pen.selectedTextRange.end] : CGRectZero;
    CGFloat top = CGRectGetMinY(caret) - pen.contentOffset.y;
    report(tall, top, top + caret.size.height, text);
}

@implementation OneVeinBox
- (void)textViewDidChange:(UITextView *)view { if (!setting) measure(view.text); }
- (void)textViewDidChangeSelection:(UITextView *)view { (void)view; if (!setting) measure(nil); }
@end

static void gone(void) {
    waits = leaves = NO;
    [window_on removeFromSuperview];
    window_on = nil;
    pen = nil;
    field = nil;
    told = nil;
}

void onevein_box_take(void) {
    if (!waits || onevein_home.held) return;
    waits = NO;
    CGPoint at = [pen convertPoint:place.at fromView:onevein_home];
    BOOL tapped = place.clicked && CGRectContainsPoint(CGRectInset(pen.bounds, -20, -20), at);
    UITextPosition *to = (tapped ? [pen closestPositionToPoint:at] : nil) ?: pen.endOfDocument;
    [pen becomeFirstResponder];
    pen.selectedTextRange = [pen textRangeFromPosition:to toPosition:to];
    measure(nil);
}

void onevein_box_leave(void) { if (leaves && !onevein_home.held) gone(); }

BOOL onevein_box_types(void) { return pen.isFirstResponder; }

void onevein_box(NSArray<NSData *> *parts, void (^tell)(NSArray *parts)) {
    say = tell;
    if (parts.count < 4 || !onevein_home) {
        if (!pen) return;
        // Another field may take over the keyboard when the finger lets go, and then it stays open.
        leaves = YES;
        window_on.hidden = YES;
        onevein_box_leave();
        return;
    }
    NSString *id = words(parts, 1);
    Place p = place = read_place(words(parts, 2));
    BOOL new = !pen || ![id isEqualToString:field];
    if (!pen) {
        box = [[OneVeinBox alloc] init];
        window_on = [[UIView alloc] init];
        window_on.clipsToBounds = YES;
        pen = [[OneVeinPen alloc] init];
        pen.backgroundColor = UIColor.clearColor;
        pen.textContainerInset = UIEdgeInsetsMake(0, SIDE, 0, SIDE);
        pen.textContainer.lineFragmentPadding = 0;
        pen.scrollsToTop = NO;
        pen.scrollEnabled = NO;
        pen.delegate = box;
        [window_on addSubview:pen];
        [onevein_home addSubview:window_on];
    }
    leaves = NO;
    window_on.hidden = NO;
    window_on.frame = p.seen;
    setting = YES;
    pen.frame = CGRectInset(CGRectOffset(p.text, -p.seen.origin.x, -p.seen.origin.y), -SIDE, 0);
    pen.tintColor = colour(p.accent);
    pen.accessibilityLabel = words(parts, 3);
    NSDictionary *how = look(p);
    // Letters that are not finished yet, as in Japanese, stay as they are.
    if (parts.count > 4 && !pen.markedTextRange && (new || ![pen.text isEqualToString:words(parts, 4)])) {
        NSString *text = words(parts, 4);
        NSUInteger caret = carry(NSMaxRange(pen.selectedRange), pen.text.length, text.length);
        pen.attributedText = [[NSAttributedString alloc] initWithString:text attributes:how];
        if (!new) pen.selectedRange = NSMakeRange(caret, 0);
    }
    pen.typingAttributes = how;
    pen.textColor = colour(p.ink);
    setting = NO;
    field = id;
    if (new) told = nil;
    if (new || !pen.isFirstResponder) waits = YES;
    onevein_box_take();
    measure(nil);
}

#else

@interface OneVeinPen : NSTextView
@end

@implementation OneVeinPen
@end

/// Cuts the text box to the part of the field that shows.
@interface OneVeinBox : NSView <NSTextViewDelegate>
@property (nonatomic, strong) NSScrollView *roll;
@property (nonatomic, strong) OneVeinPen *pen;
@property (nonatomic, weak) NSView *app;
@property (nonatomic) BOOL sends, setting;
@end

@implementation OneVeinBox
- (BOOL)isFlipped { return YES; }

/// The mouse wheel moves the page, unless the text itself has to scroll.
- (NSView *)hitTest:(NSPoint)point {
    BOOL wheel = NSApp.currentEvent.type == NSEventTypeScrollWheel;
    if (wheel && self.pen.frame.size.height <= self.roll.contentSize.height + 1) return nil;
    return [super hitTest:point];
}

- (void)measure:(NSString *)text {
    NSLayoutManager *lines = self.pen.layoutManager;
    [lines ensureLayoutForTextContainer:self.pen.textContainer];
    CGFloat tall = MAX(NSMaxY([lines usedRectForTextContainer:self.pen.textContainer]), NSMaxY(lines.extraLineFragmentRect));
    NSUInteger caret = NSMaxRange(self.pen.selectedRange), size = self.pen.string.length;
    NSRect at = lines.extraLineFragmentRect;
    if (caret < size || (size > 0 && NSIsEmptyRect(at))) at = [lines lineFragmentRectForGlyphAtIndex:[lines glyphIndexForCharacterAtIndex:MIN(caret, size - 1)] effectiveRange:NULL];
    at = [self.roll convertRect:at fromView:self.pen];
    report(tall, NSMinY(at), NSMaxY(at), text);
}
- (void)textDidChange:(NSNotification *)note { (void)note; if (!self.setting) [self measure:self.pen.string]; }
- (void)textViewDidChangeSelection:(NSNotification *)note { (void)note; if (!self.setting) [self measure:nil]; }

- (BOOL)textView:(NSTextView *)view doCommandBySelector:(SEL)command {
    (void)view;
    if (command == @selector(insertTab:) || command == @selector(insertBacktab:)) {
        // The app moves on to the next field, so it gets the key.
        [self.window makeFirstResponder:self.app];
        [NSApp postEvent:NSApp.currentEvent atStart:YES];
        return YES;
    }
    if (command == @selector(insertNewline:) && self.sends && !(NSApp.currentEvent.modifierFlags & NSEventModifierFlagShift)) {
        say(@[@"enter", field]);
        return YES;
    }
    // Escape would offer words to finish the one at the caret.
    return command == @selector(cancelOperation:) || command == @selector(complete:);
}
@end

static OneVeinBox *box;

/// The view Blood draws in.
static NSView *app_view(void) {
    for (NSWindow *window in NSApp.windows) {
        for (NSView *view in window.contentView.subviews) { if ([view isKindOfClass:NSClassFromString(@"UiMetalView")]) return view; }
    }
    return nil;
}

static OneVeinBox *make(NSView *app) {
    OneVeinBox *made = [[OneVeinBox alloc] init];
    made.clipsToBounds = YES;
    made.app = app;
    made.roll = [[NSScrollView alloc] init];
    made.roll.drawsBackground = NO;
    made.roll.borderType = NSNoBorder;
    OneVeinPen *pen = made.pen = [[OneVeinPen alloc] initWithFrame:NSMakeRect(0, 0, 100, 20)];
    pen.richText = NO;
    pen.allowsUndo = YES;
    pen.drawsBackground = NO;
    pen.textContainerInset = NSMakeSize(SIDE, 0);
    pen.textContainer.lineFragmentPadding = 0;
    pen.textContainer.widthTracksTextView = YES;
    pen.verticallyResizable = YES;
    pen.autoresizingMask = NSViewWidthSizable;
    pen.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
    // The text stays what was typed.
    pen.automaticQuoteSubstitutionEnabled = NO;
    pen.automaticDashSubstitutionEnabled = NO;
    pen.delegate = made;
    made.roll.documentView = pen;
    [made addSubview:made.roll];
    [app.superview addSubview:made positioned:NSWindowAbove relativeTo:app];
    return made;
}

void onevein_box(NSArray<NSData *> *parts, void (^tell)(NSArray *parts)) {
    say = tell;
    NSView *app = app_view();
    if (parts.count < 4 || !app) {
        if (!box) return;
        NSResponder *now = box.window.firstResponder;
        if (now == box.pen) [box.window makeFirstResponder:app];
        [box removeFromSuperview];
        box = nil;
        field = nil;
        told = nil;
        return;
    }
    NSString *id = words(parts, 1);
    Place p = read_place(words(parts, 2));
    BOOL new = !box || ![id isEqualToString:field];
    if (new) { [box removeFromSuperview]; box = make(app); }
    OneVeinPen *pen = box.pen;
    box.setting = YES;
    box.sends = p.sends;
    box.frame = [app convertRect:p.seen toView:app.superview];
    box.roll.frame = NSInsetRect(NSOffsetRect(p.text, -p.seen.origin.x, -p.seen.origin.y), -SIDE, 0);
    pen.minSize = box.roll.contentSize;
    [pen setFrameSize:NSMakeSize(box.roll.contentSize.width, MAX(pen.frame.size.height, box.roll.contentSize.height))];
    pen.insertionPointColor = colour(p.accent);
    pen.accessibilityLabel = words(parts, 3);
    NSDictionary *how = look(p);
    // Letters that are not finished yet, as in Japanese, stay as they are.
    if (parts.count > 4 && !pen.hasMarkedText && (new || ![pen.string isEqualToString:words(parts, 4)])) {
        NSString *text = words(parts, 4);
        NSUInteger caret = carry(NSMaxRange(pen.selectedRange), pen.string.length, text.length);
        pen.string = text;
        if (!new) pen.selectedRange = NSMakeRange(caret, 0);
    }
    pen.defaultParagraphStyle = how[NSParagraphStyleAttributeName];
    pen.typingAttributes = how;
    [pen.textStorage setAttributes:how range:NSMakeRange(0, pen.textStorage.length)];
    [pen sizeToFit];
    if (new) {
        field = id;
        told = nil;
        NSPoint at = [pen convertPoint:NSMakePoint(p.at.x - p.seen.origin.x, p.at.y - p.seen.origin.y) fromView:box];
        BOOL clicked = p.clicked && NSPointInRect(at, NSInsetRect(pen.bounds, -20, -20));
        pen.selectedRange = NSMakeRange(clicked ? [pen characterIndexForInsertionAtPoint:at] : pen.string.length, 0);
    }
    box.setting = NO;
    if (box.window.firstResponder != pen) [box.window makeFirstResponder:pen];
    [box measure:nil];
}

#endif
