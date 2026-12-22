import AppKit
import SwiftUI

// A read-only table: AppKit's NSTableView, because SwiftUI's Table can't
// right-align a column header before macOS 14.
struct DataColumn {
    var title: String
    var width: CGFloat
    var trailing = false  // numbers: right-aligned, monospaced digits
    var icon = false      // shows the row's icon before the text
}

struct DataRow {
    var cells: [Styled]
    var icon: NSImage?
}

extension Tone {
    var nsColor: NSColor {
        switch self {
        case .label: return .labelColor
        case .secondary: return .secondaryLabelColor
        case .green: return .systemGreen
        case .orange: return .systemOrange
        case .red: return .systemRed
        }
    }
}

struct DataTable: NSViewRepresentable {
    var columns: [DataColumn]
    var rows: [DataRow]

    func makeCoordinator() -> Coordinator { Coordinator(columns: columns) }

    func makeNSView(context: Context) -> NSScrollView {
        let table = NSTableView()
        table.style = .fullWidth
        table.allowsColumnReordering = false
        table.allowsEmptySelection = true
        table.selectionHighlightStyle = .none
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.rowHeight = 22
        table.intercellSpacing = NSSize(width: 10, height: 2)
        for (i, c) in columns.enumerated() {
            let col = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("\(i)"))
            col.title = c.title
            col.width = c.width
            col.minWidth = 40
            if c.trailing { col.headerCell.alignment = .right }
            table.addTableColumn(col)
        }
        table.dataSource = context.coordinator
        table.delegate = context.coordinator

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.rows = rows
        guard let table = scroll.documentView as? NSTableView else { return }
        table.usesAlternatingRowBackgroundColors = !rows.isEmpty  // no stripes behind the "nothing yet" message
        table.reloadData()
    }

    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        let columns: [DataColumn]
        var rows: [DataRow] = []

        init(columns: [DataColumn]) { self.columns = columns }

        func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

        func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
            guard let column, let index = Int(column.identifier.rawValue), row < rows.count else { return nil }
            let spec = columns[index]
            let cell = tableView.makeView(withIdentifier: column.identifier, owner: nil) as? NSTableCellView
                ?? makeCell(column.identifier, spec)
            let value = index < rows[row].cells.count ? rows[row].cells[index] : Styled("")
            cell.textField?.stringValue = value.text
            cell.textField?.textColor = value.tone.nsColor
            if spec.icon {
                cell.imageView?.image = rows[row].icon
                cell.imageView?.isHidden = rows[row].icon == nil
            }
            return cell
        }

        private func makeCell(_ id: NSUserInterfaceItemIdentifier, _ spec: DataColumn) -> NSTableCellView {
            let cell = NSTableCellView()
            cell.identifier = id
            let text = NSTextField(labelWithString: "")
            text.font = spec.trailing ? .monospacedDigitSystemFont(ofSize: 12, weight: .regular) : .systemFont(ofSize: 12)
            text.alignment = spec.trailing ? .right : .left
            text.lineBreakMode = .byTruncatingTail
            text.translatesAutoresizingMaskIntoConstraints = false
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            cell.addSubview(text)
            cell.textField = text
            var constraints = [
                text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            ]
            if spec.icon {
                let image = NSImageView()
                image.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(image)
                cell.imageView = image
                constraints += [
                    image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
                    image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    image.widthAnchor.constraint(equalToConstant: 16),
                    image.heightAnchor.constraint(equalToConstant: 16),
                    text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 6),
                ]
            } else {
                constraints.append(text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2))
            }
            NSLayoutConstraint.activate(constraints)
            return cell
        }
    }
}

extension View {
    // A table's message when it has no rows, and the rounded corners every table has.
    func tableChrome(empty: String?, isEmpty: Bool) -> some View {
        self
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay {
                if isEmpty, let empty {
                    Text(empty)
                        .font(.system(size: 12))
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                        .padding(.horizontal, 10)
                        .offset(y: 10)
                }
            }
    }
}
