#import "AGUI.h"

#include <cmath>

NSTextField *AGLabel(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *l = [NSTextField labelWithString:text];
    l.font = [NSFont systemFontOfSize:size weight:weight];
    l.textColor = color;
    return l;
}

NSTextField *AGMono(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color) {
    NSTextField *l = AGLabel(text, size, weight, color);
    l.font = [NSFont monospacedDigitSystemFontOfSize:size weight:weight];
    return l;
}

NSTextField *AGWrapping(NSString *text, CGFloat size, NSColor *color) {
    NSTextField *l = [NSTextField wrappingLabelWithString:text];
    l.font = [NSFont systemFontOfSize:size];
    l.textColor = color;
    l.selectable = NO;
    [l setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                forOrientation:NSLayoutConstraintOrientationHorizontal];
    return l;
}

NSString *AGMs(id number) {
    if (![number isKindOfClass:NSNumber.class]) return @"—";
    const double v = [number doubleValue];
    if (v < 0) return @"—";
    return [NSString stringWithFormat:(v < 10 ? @"%.1f ms" : @"%.0f ms"), v];
}

NSString *AGSaved(double ms) {
    if (std::fabs(ms) < 0.5) return @"no change";
    return [NSString stringWithFormat:@"%.0f ms %@", std::fabs(ms), ms > 0 ? @"less" : @"more"];
}

NSString *AGAgo(NSTimeInterval secs) {
    if (secs < 60) return [NSString stringWithFormat:@"%.0fs ago", MAX(secs, 0)];
    if (secs < 3600) return [NSString stringWithFormat:@"%.0fm ago", secs / 60];
    if (secs < 86400) return [NSString stringWithFormat:@"%.0fh ago", secs / 3600];
    return [NSString stringWithFormat:@"%.0fd ago", secs / 86400];
}

NSString *AGDuration(long long s) {
    if (s < 0) s = 0;
    if (s >= 3600) return [NSString stringWithFormat:@"%lldh %02lldm", s / 3600, (s / 60) % 60];
    if (s >= 60) return [NSString stringWithFormat:@"%lldm %02llds", s / 60, s % 60];
    return [NSString stringWithFormat:@"%llds", s];
}

NSString *AGClock(double epoch) {
    static NSDateFormatter *today, *other;
    if (!today) {
        today = [NSDateFormatter new];
        today.dateStyle = NSDateFormatterNoStyle;
        today.timeStyle = NSDateFormatterShortStyle;
        other = [NSDateFormatter new];
        other.dateStyle = NSDateFormatterMediumStyle;
        other.timeStyle = NSDateFormatterShortStyle;
        other.doesRelativeDateFormatting = YES;
    }
    NSDate *d = [NSDate dateWithTimeIntervalSince1970:epoch];
    return [NSCalendar.currentCalendar isDateInToday:d] ? [today stringFromDate:d] : [other stringFromDate:d];
}

NSString *AGRate(double bps) {
    if (bps < 1) return @"—";
    if (bps < 1000) return [NSString stringWithFormat:@"%.0f B/s", bps];
    if (bps < 1000 * 1000) return [NSString stringWithFormat:@"%.1f KB/s", bps / 1000];
    return [NSString stringWithFormat:@"%.1f MB/s", bps / 1000 / 1000];
}

NSStackView *AGStack(NSArray<NSView *> *views, NSUserInterfaceLayoutOrientation orientation, CGFloat spacing) {
    NSStackView *s = [NSStackView stackViewWithViews:views];
    s.orientation = orientation;
    s.spacing = spacing;
    s.alignment = orientation == NSUserInterfaceLayoutOrientationVertical ? NSLayoutAttributeLeading
                                                                          : NSLayoutAttributeCenterY;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    if (orientation == NSUserInterfaceLayoutOrientationHorizontal) {
        // Rows stretch their low-hugging view; the default gravity areas would bunch views up.
        s.distribution = NSStackViewDistributionFill;
    }
    return s;
}

void AGPin(NSView *child, NSView *parent, NSEdgeInsets in) {
    child.translatesAutoresizingMaskIntoConstraints = NO;
    if (child.superview != parent) [parent addSubview:child];
    [NSLayoutConstraint activateConstraints:@[
        [child.leadingAnchor constraintEqualToAnchor:parent.leadingAnchor constant:in.left],
        [child.trailingAnchor constraintEqualToAnchor:parent.trailingAnchor constant:-in.right],
        [child.topAnchor constraintEqualToAnchor:parent.topAnchor constant:in.top],
        [child.bottomAnchor constraintEqualToAnchor:parent.bottomAnchor constant:-in.bottom],
    ]];
}

NSBox *AGCard(NSView *content, CGFloat inset) {
    NSBox *box = [NSBox new];
    box.boxType = NSBoxCustom;
    box.titlePosition = NSNoTitle;
    box.cornerRadius = 10;
    box.borderWidth = 1;
    box.borderColor = NSColor.separatorColor;
    box.fillColor = NSColor.controlBackgroundColor;
    box.contentViewMargins = NSZeroSize;
    box.translatesAutoresizingMaskIntoConstraints = NO;
    AGPin(content, box.contentView, NSEdgeInsetsMake(inset, inset, inset, inset));
    return box;
}

NSView *AGStat(NSString *caption, NSTextField *__strong *value_out) {
    NSTextField *v = AGMono(@"—", 20, NSFontWeightSemibold, NSColor.labelColor);
    NSTextField *c = AGLabel(caption, 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
    *value_out = v;
    return AGCard(AGStack(@[ v, c ], NSUserInterfaceLayoutOrientationVertical, 2), 10);
}

NSView *AGSectionTitle(NSString *title, NSString *caption) {
    NSTextField *t = AGLabel(title, 13, NSFontWeightSemibold, NSColor.labelColor);
    if (!caption.length) return t;
    NSTextField *c = AGLabel(caption, 11, NSFontWeightRegular, NSColor.secondaryLabelColor);
    NSStackView *s = AGStack(@[ t, c ], NSUserInterfaceLayoutOrientationHorizontal, 8);
    s.alignment = NSLayoutAttributeFirstBaseline;
    return s;
}

void AGAddFull(NSStackView *stack, NSView *view) {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [stack addArrangedSubview:view];
    [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor
                                     constant:-(stack.edgeInsets.left + stack.edgeInsets.right)].active = YES;
}

void AGExpand(NSView *view, NSLayoutConstraintOrientation orientation) {
    [view setContentHuggingPriority:1 forOrientation:orientation];
    [view setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow forOrientation:orientation];
    if ([view isKindOfClass:NSStackView.class]) [(NSStackView *)view setHuggingPriority:1 forOrientation:orientation];
}

NSImageView *AGSymbol(NSString *name, CGFloat size, NSColor *color) {
    NSImage *img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
    NSImageSymbolConfiguration *cfg = [NSImageSymbolConfiguration configurationWithPointSize:size
                                                                                      weight:NSFontWeightRegular];
    NSImageView *iv = [NSImageView imageViewWithImage:[img imageWithSymbolConfiguration:cfg] ?: [NSImage new]];
    if (color) iv.contentTintColor = color;
    iv.translatesAutoresizingMaskIntoConstraints = NO;
    [iv setContentHuggingPriority:NSLayoutPriorityRequired forOrientation:NSLayoutConstraintOrientationHorizontal];
    return iv;
}
