#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

// A read-only, view-based table filled from dictionaries.
//
// Columns: @[ identifier, title, width, @(right_aligned) ], and for the first
// column optionally a fifth element @YES to show icons. Rows: column
// identifier -> NSString, plus optional keys "_icon" (NSImage, first column)
// and "_color.<identifier>" (NSColor).
@interface AGTable : NSObject <NSTableViewDataSource, NSTableViewDelegate>
- (instancetype)initWithColumns:(NSArray<NSArray *> *)columns;
@property (nonatomic, readonly) NSView *view;
@property (nonatomic, readonly) NSTableView *table;
@property (nonatomic, copy) NSString *emptyText;
@property (nonatomic, copy) NSArray<NSDictionary *> *rows;
@end

NS_ASSUME_NONNULL_END
