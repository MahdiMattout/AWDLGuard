import AppKit
import SwiftUI

extension Tone {
    var color: Color {
        switch self {
        case .label: return .primary
        case .secondary: return .secondary
        case .green: return Color(nsColor: .systemGreen)
        case .orange: return Color(nsColor: .systemOrange)
        case .red: return Color(nsColor: .systemRed)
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

// A value over its caption; pointing at it explains the term.
struct Stat: View {
    var caption: String
    var value: Styled
    var help: String
    var size: CGFloat = 17

    init(_ caption: String, _ value: Styled, help: String, size: CGFloat = 17) {
        (self.caption, self.value, self.help, self.size) = (caption, value, help, size)
    }

    init(_ caption: String, _ value: String, help: String, size: CGFloat = 17) {
        self.init(caption, Styled(value), help: help, size: size)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: size, weight: .semibold)).monospacedDigit()
            Text(caption).font(.system(size: size > 15 ? 11 : 10)).foregroundColor(.secondary)
        }
        .lineLimit(1)
        .help(help)
        .accessibilityElement(children: .combine)
    }
}

// A Stat in its own box.
struct StatCard: View {
    var stat: Stat

    init(_ caption: String, _ value: Styled, help: String = "") { stat = Stat(caption, value, help: help) }
    init(_ caption: String, _ value: String, help: String = "") { self.init(caption, Styled(value), help: help) }

    var body: some View { Card(padding: 10) { stat } }
}

// The switch that turns protection on and off.
struct BlockSwitch: View {
    @EnvironmentObject private var model: AppModel
    var info: ProtectionInfo

    var body: some View {
        Toggle("Block AWDL", isOn: Binding(get: { info.guardOn }, set: { model.send($0 ? "GUARD ON" : "GUARD OFF") }))
            .toggleStyle(.switch).labelsHidden().disabled(!info.canSwitch)
    }
}

// "● Steady": how the connection is doing.
struct Verdict: View {
    var info: ConnectionInfo
    var size: CGFloat = 13

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(info.tone.color).frame(width: 8, height: 8).accessibilityHidden(true)
            Text(info.title).font(.system(size: size, weight: .semibold))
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

// The dashboard while the background service doesn't answer: there is nothing else to show.
struct ServiceDownView: View {
    let banner: HelperBanner
    let repair: () -> Void

    var body: some View {
        let info = ProtectionInfo(status: nil)
        VStack(spacing: 12) {
            Image(systemName: info.symbol).font(.system(size: 44)).foregroundColor(info.tone.color)
            Text(info.title).font(.system(size: 22, weight: .bold))
            Text(banner.text).font(.system(size: 13)).foregroundColor(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if let button = banner.button {
                Button(button, action: repair).keyboardShortcut(.defaultAction).controlSize(.large).padding(.top, 6)
            }
        }
        .frame(maxWidth: 420, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .padding(20)
    }
}

// The tabs' layout: standard margins, 14 pt between sections.
struct TabPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
