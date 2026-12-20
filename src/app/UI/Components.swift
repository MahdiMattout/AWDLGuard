import AppKit
import SwiftUI

extension Tone {
    var color: Color {
        switch self {
        case .label: return .primary
        case .secondary: return .secondary
        case .tertiary: return Color(nsColor: .tertiaryLabelColor)
        case .green: return Color(nsColor: .systemGreen)
        case .orange: return Color(nsColor: .systemOrange)
        case .red: return Color(nsColor: .systemRed)
        case .accent: return .accentColor
        }
    }
}

extension Text {
    init(_ styled: Styled) {
        self = Text(styled.text).foregroundColor(styled.tone.color)
    }
}

// A rounded, bordered box.
struct Card<Content: View>: View {
    var padding: CGFloat = 14
    var fillHeight = false  // take the height the parent offers
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor)))
    }
}

// A big value over a caption.
struct StatCard: View {
    var caption: String
    var value: Styled
    var size: CGFloat = 20

    init(_ caption: String, _ value: String, size: CGFloat = 20) {
        self.init(caption, Styled(value), size: size)
    }

    init(_ caption: String, _ value: Styled, size: CGFloat = 20) {
        self.caption = caption
        self.value = value
        self.size = size
    }

    var body: some View {
        Card(padding: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(value).font(.system(size: size, weight: .semibold)).monospacedDigit().lineLimit(1)
                Text(caption).font(.system(size: 11)).foregroundColor(.secondary).lineLimit(1)
            }
        }
    }
}

struct SectionTitle: View {
    var title: String
    var caption: String?

    init(_ title: String, _ caption: String? = nil) {
        self.title = title
        self.caption = caption
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold))
            if let caption { Text(caption).font(.system(size: 11)).foregroundColor(.secondary) }
        }
    }
}

// The tabs' layout: standard margins, 14 pt between sections.
// The notice shown when the helper is missing, stopped, outdated or can't be
// installed yet, with the button that fixes it. Used by the popover and the dashboard.
struct HelperBannerView: View {
    let banner: HelperBanner
    let action: () -> Void
    var isDefault = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(banner.text).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            if let button = banner.button {
                if isDefault {
                    Button(button, action: action).keyboardShortcut(.defaultAction)
                } else {
                    Button(button, action: action)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color(nsColor: .systemOrange).opacity(0.15)))
    }
}

struct TabPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
