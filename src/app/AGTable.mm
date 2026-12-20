#import "AGTable.h"

@implementation AGTable {
    NSArray<NSArray *> *_columns;
    NSTextField *_empty;
    NSScrollView *_scroll;
}

- (instancetype)initWithColumns:(NSArray<NSArray *> *)columns {
    if (!(self = [super init])) return nil;
    _columns = [columns copy];
    _rows = @[];

    _table = [NSTableView new];
    _table.style = NSTableViewStyleFullWidth;
    _table.usesAlternatingRowBackgroundColors = YES;
    _table.allowsColumnReordering = NO;
    _table.allowsEmptySelection = YES;
    _table.selectionHighlightStyle = NSTableViewSelectionHighlightStyleNone;
    _table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    _table.rowHeight = 22;
    _table.intercellSpacing = NSMakeSize(10, 2);
    for (NSArray *c in columns) {
        NSTableColumn *col = [[NSTableColumn alloc] initWithIdentifier:c[0]];
        col.title = c[1];
        col.width = [c[2] doubleValue];
        col.minWidth = 40;
        if ([c[3] boolValue]) col.headerCell.alignment = NSTextAlignmentRight;
        [_table addTableColumn:col];
    }
    _table.dataSource = self;
    _table.delegate = self;

    _scroll = [NSScrollView new];
    _scroll.documentView = _table;
    _scroll.hasVerticalScroller = YES;
    _scroll.autohidesScrollers = YES;
    _scroll.borderType = NSNoBorder;
    _scroll.translatesAutoresizingMaskIntoConstraints = NO;

    _empty = [NSTextField wrappingLabelWithString:@""];
    _empty.selectable = NO;
    _empty.preferredMaxLayoutWidth = 420;  // wraps instead of widening the table
    [_empty setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    _empty.font = [NSFont systemFontOfSize:12];
    _empty.textColor = NSColor.secondaryLabelColor;
    _empty.alignment = NSTextAlignmentCenter;
    _empty.translatesAutoresizingMaskIntoConstraints = NO;

    NSView *container = [NSView new];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    container.wantsLayer = YES;
    container.layer.cornerRadius = 8;
    container.layer.masksToBounds = YES;
    [container addSubview:_scroll];
    [container addSubview:_empty];
    [NSLayoutConstraint activateConstraints:@[
        [_scroll.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [_scroll.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [_scroll.topAnchor constraintEqualToAnchor:container.topAnchor],
        [_scroll.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
        [_empty.centerXAnchor constraintEqualToAnchor:container.centerXAnchor],
        [_empty.centerYAnchor constraintEqualToAnchor:container.centerYAnchor constant:10],
        [_empty.widthAnchor constraintLessThanOrEqualToAnchor:container.widthAnchor constant:-20],
    ]];
    _view = container;
    [self refreshEmpty];
    return self;
}

- (void)setEmptyText:(NSString *)emptyText {
    _emptyText = [emptyText copy];
    [self refreshEmpty];
}

- (void)setRows:(NSArray<NSDictionary *> *)rows {
    _rows = [rows copy] ?: @[];
    [_table reloadData];
    [self refreshEmpty];
}

- (void)refreshEmpty {
    _empty.stringValue = _emptyText ?: @"";
    _empty.hidden = _rows.count > 0;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return (NSInteger)_rows.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    NSString *ident = column.identifier;
    NSArray *spec = nil;
    for (NSArray *c in _columns)
        if ([c[0] isEqualToString:ident]) spec = c;
    const BOOL right = [spec[3] boolValue];
    const BOOL first = [_columns.firstObject[0] isEqualToString:ident] && spec.count > 4 && [spec[4] boolValue];

    NSTableCellView *cell = [tableView makeViewWithIdentifier:ident owner:self];
    if (!cell) {
        cell = [NSTableCellView new];
        cell.identifier = ident;
        NSTextField *tf = [NSTextField labelWithString:@""];
        tf.lineBreakMode = NSLineBreakByTruncatingTail;
        tf.font = right ? [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular]
                        : [NSFont systemFontOfSize:12];
        tf.alignment = right ? NSTextAlignmentRight : NSTextAlignmentLeft;
        tf.translatesAutoresizingMaskIntoConstraints = NO;
        [tf setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                     forOrientation:NSLayoutConstraintOrientationHorizontal];
        [cell addSubview:tf];
        cell.textField = tf;
        NSLayoutXAxisAnchor *leading = cell.leadingAnchor;
        CGFloat gap = 2;
        if (first) {
            NSImageView *iv = [NSImageView new];
            iv.translatesAutoresizingMaskIntoConstraints = NO;
            iv.imageScaling = NSImageScaleProportionallyUpOrDown;
            [cell addSubview:iv];
            cell.imageView = iv;
            [NSLayoutConstraint activateConstraints:@[
                [iv.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:2],
                [iv.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
                [iv.widthAnchor constraintEqualToConstant:16],
                [iv.heightAnchor constraintEqualToConstant:16],
            ]];
            leading = iv.trailingAnchor;
            gap = 6;
        }
        [NSLayoutConstraint activateConstraints:@[
            [tf.leadingAnchor constraintEqualToAnchor:leading constant:gap],
            [tf.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-2],
            [tf.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        ]];
    }
    NSDictionary *r = _rows[(NSUInteger)row];
    cell.textField.stringValue = r[ident] ?: @"";
    NSColor *color = r[[@"_color." stringByAppendingString:ident]];
    cell.textField.textColor = color ?: NSColor.labelColor;
    if (first) {
        cell.imageView.image = r[@"_icon"];
        cell.imageView.hidden = r[@"_icon"] == nil;
    }
    return cell;
}

@end
