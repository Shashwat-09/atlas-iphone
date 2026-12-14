import SwiftUI
import UIKit
import AtlasKit
import AtlasUI

// MARK: - The pill with the eyes

/// A black pill, like the Dynamic Island, with Atlas's eyes in it. It widens while listening.
struct ChatPill: View {
    let state: EyesState
    let level: Double
    let wide: Bool
    let label: String

    @Environment(\.look) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The pill is black in every theme, so the eyes use the dark colours.
        let dark = Look.make(theme: look.theme, isDark: true)
        ZStack {
            Capsule().fill(Color.black)
            AtlasEyes(state: state, size: 28, level: level)
                .environment(\.look, dark)
        }
        .frame(width: wide ? 220 : 124, height: 44)
        .overlay(Capsule().stroke(look.palette.line, lineWidth: 1))
        .animation(reduceMotion ? nil : Animation.spring(response: 0.4, dampingFraction: 0.75), value: wide)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
    }
}

// MARK: - Talk button

/// The round button: tap to talk or hold and let go. While Atlas answers it is Stop. With words typed it sends.
struct TalkButton: View {
    let mode: ChatController.TalkMode
    let onPress: () -> Void
    let onRelease: (_ held: Double, _ modeAtPress: ChatController.TalkMode) -> Void
    let onTap: () -> Void

    @Environment(\.look) private var look
    @State private var downAt: Date?
    @State private var modeAtPress: ChatController.TalkMode = .talk

    private var symbol: String {
        switch mode {
        case .talk: return "mic.fill"
        case .stopListening: return "stop.fill"
        case .send: return "arrow.up"
        case .stopAnswer: return "stop.fill"
        case .busy: return "ellipsis"
        case .offline: return "mic.slash.fill"
        }
    }

    private var spoken: String {
        switch mode {
        case .talk: return "Talk to Atlas"
        case .stopListening: return "Stop listening"
        case .send: return "Send"
        case .stopAnswer: return "Stop Atlas"
        case .busy: return "Atlas is working on it"
        case .offline: return "Talking needs your laptop"
        }
    }

    private var enabled: Bool {
        return mode != .busy && mode != .offline
    }

    private var fill: Color {
        if !enabled { return look.palette.surface2 }
        return look.theme == .notebook ? look.palette.ink : look.palette.accent
    }

    private var glyph: Color {
        if !enabled { return look.palette.ink2 }
        return look.theme == .notebook ? look.palette.page : look.palette.onAccent
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 20, weight: .semibold))
            .foregroundStyle(glyph)
            .frame(width: 52, height: 52)
            .background(fill, in: Circle())
            .contentShape(Circle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if downAt == nil && enabled {
                            downAt = Date()
                            modeAtPress = mode
                            Haptics.prepareForTouch()
                            onPress()
                        }
                    }
                    .onEnded { _ in
                        if let t0 = downAt {
                            onRelease(Date().timeIntervalSince(t0), modeAtPress)
                        }
                        downAt = nil
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if enabled { onTap() } }
    }
}

// MARK: - One turn

/// The question as a heading, the answer written below it. Touch and hold the answer for Copy, Share, Read Aloud.
struct ChatTurnView: View {
    let turn: Turn
    let onReadAloud: (String) -> Void

    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !turn.question.isEmpty {
                if let t = turn.time {
                    Text("You asked, \(HomeLogic.clock(t))")
                        .font(look.caption)
                        .foregroundStyle(look.palette.ink2)
                }
                Text(turn.question)
                    .font(look.heading)
                    .foregroundStyle(look.palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityAddTraits(.isHeader)
            }
            answer
            sourcesRow
            if let f = ChatTurns.footer(tier: turn.tier), !turn.streaming {
                Text(f)
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
            }
            if let n = turn.note {
                Text(n)
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var answer: some View {
        if turn.answer.isEmpty {
            if turn.streaming {
                Text(turn.step ?? "Thinking")
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
            }
        } else {
            let blocks = MiniMarkdown.parse(turn.answer)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(blocks.enumerated()), id: \.offset) { pair in
                    blockView(pair.element, first: pair.offset == 0)
                }
                if turn.streaming, let s = turn.step {
                    Text(s)
                        .font(look.caption)
                        .foregroundStyle(look.palette.ink2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .contextMenu {
                Button {
                    UIPasteboard.general.string = MiniMarkdown.plainText(turn.answer, includeCode: true)
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                }
                ShareLink(item: MiniMarkdown.plainText(turn.answer, includeCode: true)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                Button {
                    onReadAloud(turn.answer)
                } label: {
                    Label("Read Aloud", systemImage: "speaker.wave.2")
                }
            }
        }
    }

    @ViewBuilder
    private func blockView(_ b: MDBlock, first: Bool) -> some View {
        switch b {
        case .paragraph(let s):
            if first {
                Text(MiniMarkdown.highlighted(s, color: look.palette.accent.opacity(0.22), requireEnd: turn.streaming))
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Text(MiniMarkdown.attributed(s))
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .heading(let s):
            Text(MiniMarkdown.attributed(s))
                .font(look.heading)
                .foregroundStyle(look.palette.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
        case .bullet(let s):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\u{2022}")
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
                Text(MiniMarkdown.attributed(s))
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .numbered(let n, let s):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(n).")
                    .font(look.body.monospacedDigit())
                    .foregroundStyle(look.palette.ink2)
                Text(MiniMarkdown.attributed(s))
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .code(let s):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(s)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(look.palette.ink)
                    .padding(10)
            }
            .background(look.palette.surface2, in: RoundedRectangle(cornerRadius: min(look.radius, 10), style: .continuous))
        }
    }

    @ViewBuilder
    private var sourcesRow: some View {
        let links = turn.sources.filter { Self.webURL($0.url) != nil }
        if !links.isEmpty && !turn.streaming {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(Array(links.enumerated()), id: \.offset) { pair in
                        if let url = Self.webURL(pair.element.url) {
                            Link(destination: url) {
                                Text("\(pair.element.n > 0 ? String(pair.element.n) : String(pair.offset + 1)) \(Self.siteName(pair.element, url: url))")
                                    .font(look.caption)
                                    .underline()
                                    .foregroundStyle(look.palette.ink2)
                                    .frame(minHeight: 32)
                            }
                        }
                    }
                }
            }
        }
    }

    static func webURL(_ s: String) -> URL? {
        guard let u = URL(string: s), let scheme = u.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return u
    }

    static func siteName(_ s: ChatSource, url: URL) -> String {
        if !s.site.isEmpty { return s.site }
        if let h = url.host { return h.hasPrefix("www.") ? String(h.dropFirst(4)) : h }
        return s.title
    }
}
