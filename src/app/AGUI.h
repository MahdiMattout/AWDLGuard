#import <Cocoa/Cocoa.h>

// Small helpers shared by the dashboard window's tabs.

NS_ASSUME_NONNULL_BEGIN

NSTextField *AGLabel(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color);
NSTextField *AGMono(NSString *text, CGFloat size, NSFontWeight weight, NSColor *color);  // tabular digits
NSTextField *AGWrapping(NSString *text, CGFloat size, NSColor *color);

NSString *AGMs(id _Nullable number);  // "12 ms", "3.4 ms"; "—" when missing or negative
NSString *AGSaved(double ms);         // "38 ms less" / "4 ms more" / "no change"
NSString *AGAgo(NSTimeInterval secs);
NSString *AGDuration(long long secs);  // "1h 05m", "4m 10s", "12s"
NSString *AGClock(double epoch);       // "14:05" today, "Dec 19, 14:05" otherwise
NSString *AGRate(double bytes_per_second);

NSStackView *AGStack(NSArray<NSView *> *views, NSUserInterfaceLayoutOrientation orientation, CGFloat spacing);
void AGPin(NSView *child, NSView *parent, NSEdgeInsets insets);

// A rounded, bordered box around `content`.
NSBox *AGCard(NSView *content, CGFloat inset);

// Big value over a caption; *value_out receives the value label.
NSView *AGStat(NSString *caption, NSTextField *_Nullable __strong *_Nonnull value_out);

NSView *AGSectionTitle(NSString *title, NSString *_Nullable caption);

// Adds `view` to a vertical stack and makes it as wide as the stack's content.
void AGAddFull(NSStackView *stack, NSView *view);

// Lets `view` take the spare room in a horizontal row (or a vertical stack).
void AGExpand(NSView *view, NSLayoutConstraintOrientation orientation);

NSImageView *AGSymbol(NSString *name, CGFloat size, NSColor *_Nullable color);

NS_ASSUME_NONNULL_END
