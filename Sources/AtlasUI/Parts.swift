// Parts.swift
// Small shared building blocks that wear the current theme (read from @Environment(\.look)).
// Everything here is solid: glass lives only in the tab bar. No cards pop up for everyday actions; a short
// status line says what happened.

import SwiftUI

// MARK: - Page

/// A solid themed page. Content scrolls under the tab bar (leave `bottomInset` for it). Optional eyes in the header.
public struct AtlasPage<Content: View>: View {
    @Environment(\.look) private var look
    private let eyes: EyesState?
    private let eyesLevel: Double
    private let bottomInset: CGFloat
    private let content: Content

    public init(eyes: EyesState? = nil, eyesLevel: Double = 0, bottomInset: CGFloat = 96,
                @ViewBuilder content: () -> Content) {
        self.eyes = eyes
        self.eyesLevel = eyesLevel
        self.bottomInset = bottomInset
        self.content = content()
    }

    public var body: some View {
        ZStack {
            look.palette.page.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let state = eyes {
                        HStack {
                            AtlasEyes(state: state, size: look.theme == .halo ? 72 : 48, level: eyesLevel)
                            Spacer(minLength: 0)
                        }
                    }
                    content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.top, 8)
            }
            .contentMargins(.bottom, bottomInset, for: .scrollContent)
            .safeAreaInset(edge: .top, spacing: 0) {
                // A solid strip in the page colour over the status bar, so scrolled content never shows under the clock.
                Color.clear
                    .frame(height: 0)
                    .background(look.palette.page, ignoresSafeAreaEdges: .top)
            }
        }
        .foregroundStyle(look.palette.ink)
    }
}

// MARK: - Text

public struct PageTitle: View {
    @Environment(\.look) private var look
    private let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(text)
            .font(look.title)
            .foregroundStyle(look.palette.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }
}

/// A small label above a group. Sentence case, never upper case.
public struct SectionLabel: View {
    @Environment(\.look) private var look
    private let text: String

    public init(_ text: String) {
        self.text = text
    }

    public var body: some View {
        Text(text)
            .font(look.label)
            .foregroundStyle(look.palette.ink2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Row

/// One line of a list: title, optional detail, optional trailing view. At least 44 pt tall.
public struct AtlasRow<Trailing: View>: View {
    @Environment(\.look) private var look
    private let title: String
    private let detail: String?
    private let trailing: Trailing

    public init(_ title: String, detail: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                if let detail = detail {
                    Text(detail)
                        .font(look.caption)
                        .foregroundStyle(look.palette.ink2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
                .foregroundStyle(look.palette.ink2)
        }
        .padding(.vertical, 8)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(look.palette.line)
                .frame(height: 1)
        }
    }
}

extension AtlasRow where Trailing == EmptyView {
    public init(_ title: String, detail: String? = nil) {
        self.init(title, detail: detail) { EmptyView() }
    }
}

// MARK: - Buttons

public enum PillStyle {
    case primary, secondary, outline
}

public struct PillButton: View {
    @Environment(\.look) private var look
    private let title: String
    private let style: PillStyle
    private let action: () -> Void

    public init(_ title: String, style: PillStyle = .primary, action: @escaping () -> Void) {
        self.title = title
        self.style = style
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(title)
        }
        .buttonStyle(PillButtonStyle(look: look, kind: style))
    }
}

private struct PillButtonStyle: ButtonStyle {
    let look: Look
    let kind: PillStyle
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    private var shape: AnyShape {
        switch look.theme {
        case .notebook: return AnyShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        case .halo: return AnyShape(Capsule())
        case .native: return AnyShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        case .quiet: return AnyShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        }
    }

    /// fill, text, ring
    private var colors: (Color, Color, Color) {
        let p = look.palette
        if look.theme == .quiet {
            // Quiet: outline buttons only.
            switch kind {
            case .primary: return (Color.clear, p.ink, p.ink)
            case .secondary: return (Color.clear, p.ink, p.ink2)
            case .outline: return (Color.clear, p.ink2, p.ink2)
            }
        }
        switch kind {
        case .primary:
            let fill = look.theme == .notebook ? p.ink : p.accent
            let text = look.theme == .notebook ? p.page : p.onAccent
            return (fill, text, Color.clear)
        case .secondary:
            return (p.surface2, p.ink, Color.clear)
        case .outline:
            return (Color.clear, p.ink, p.ink2)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let c = colors
        let pressed = configuration.isPressed
        return configuration.label
            .font(look.body.weight(.semibold))
            .foregroundStyle(c.1)
            .padding(.horizontal, 22)
            .frame(minHeight: 44)
            .background(c.0, in: shape)
            .overlay(shape.stroke(c.2, lineWidth: look.theme == .quiet ? 1.5 : 1))
            .contentShape(shape)
            .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
            .opacity(isEnabled ? (pressed ? 0.85 : 1) : 0.45)
            .animation(reduceMotion ? nil : Animation.spring(response: 0.25, dampingFraction: 0.7), value: pressed)
    }
}

// MARK: - Status line

/// "Saved to Atlas." in place of a pop-up: one short line, shown about 4 seconds, with an optional Undo.
/// Set the binding to a message to show it; it clears itself. It is not an alert and not a card.
public struct StatusLine: View {
    @Environment(\.look) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding private var message: String?
    private let undoTitle: String
    private let onUndo: (() -> Void)?

    public init(message: Binding<String?>, undoTitle: String = "Undo", onUndo: (() -> Void)? = nil) {
        self._message = message
        self.undoTitle = undoTitle
        self.onUndo = onUndo
    }

    public var body: some View {
        VStack(spacing: 0) {
            if let text = message {
                HStack(spacing: 12) {
                    Text(text)
                        .font(look.body)
                        .foregroundStyle(look.palette.ink)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let undo = onUndo {
                        Button(undoTitle) {
                            undo()
                            message = nil
                        }
                        .font(look.body.weight(.semibold))
                        .foregroundStyle(look.palette.accent)
                        .frame(minWidth: 44, minHeight: 44)
                    }
                }
                .frame(minHeight: 44)
                .transition(.opacity)
                .task(id: text) {
                    AccessibilityNotification.Announcement(text).post()
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    if Task.isCancelled { return }
                    await MainActor.run {
                        message = nil
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : Animation.easeInOut(duration: 0.2), value: message)
    }
}

// MARK: - Index tabs (filters)

/// Notebook's coloured paper index tabs, used as filters. Other themes show their own chips.
public struct IndexTabs: View {
    @Environment(\.look) private var look
    private let items: [String]
    @Binding private var selection: String

    public init(_ items: [String], selection: Binding<String>) {
        self.items = items
        self._selection = selection
    }

    public var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            if look.theme == .halo {
                row
                    .padding(4)
                    .background(Capsule().fill(look.palette.surface2))
            } else {
                row
                    .padding(.horizontal, 2)
            }
        }
    }

    private var row: some View {
        HStack(spacing: look.theme == .notebook ? 4 : 8) {
            ForEach(Array(items.enumerated()), id: \.offset) { pair in
                chip(pair.element, index: pair.offset)
            }
        }
    }

    private func chip(_ item: String, index: Int) -> some View {
        let isOn = item == selection
        let traits: AccessibilityTraits = isOn ? [.isButton, .isSelected] : [.isButton]
        return Button {
            selection = item
        } label: {
            chipLabel(item, index: index, isOn: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(traits)
    }

    @ViewBuilder
    private func chipLabel(_ item: String, index: Int, isOn: Bool) -> some View {
        let p = look.palette
        let text = Text(item).font(look.body.weight(.semibold)).lineLimit(1)
        switch look.theme {
        case .notebook:
            let c = notebookIndexColors[index % notebookIndexColors.count]
            let paper: Color = p.isDark ? (isOn ? c.bright : Color(atlasHex: 0x1C1C1E)) : (isOn ? p.page : c.light)
            let ink: Color = p.isDark ? (isOn ? Color(atlasHex: 0x000000) : Color(atlasHex: 0xEBEBF5)) : Color(atlasHex: 0x141414)
            let edge: Color = p.isDark ? c.bright : c.light
            let shape = UnevenRoundedRectangle(topLeadingRadius: 11, bottomLeadingRadius: 2,
                                               bottomTrailingRadius: 2, topTrailingRadius: 11,
                                               style: .continuous)
            text
                .foregroundStyle(ink)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(paper, in: shape)
                .overlay(alignment: p.isDark ? .top : .bottom) {
                    Rectangle()
                        .fill(edge)
                        .frame(height: 3)
                        .opacity(p.isDark ? (isOn ? 0 : 1) : (isOn ? 1 : 0))
                }
                .clipShape(shape)
        case .halo:
            text
                .foregroundStyle(isOn ? p.ink : p.ink2)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(Capsule().fill(isOn ? p.surface : Color.clear))
        case .native:
            text
                .foregroundStyle(isOn ? p.onAccent : p.ink)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(Capsule().fill(isOn ? p.accent : p.surface2))
        case .quiet:
            text
                .foregroundStyle(isOn ? p.ink : p.ink2)
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(isOn ? p.ink : p.ink2.opacity(0.6), lineWidth: isOn ? 1.5 : 1)
                )
        }
    }
}

// MARK: - Loading and empty

/// A calm placeholder while something loads: a soft slow pulse (still when Reduce Motion is on).
public struct SkeletonBlock: View {
    @Environment(\.look) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dim = false
    private let width: CGFloat?
    private let height: CGFloat

    public init(width: CGFloat? = nil, height: CGFloat = 16) {
        self.width = width
        self.height = height
    }

    public var body: some View {
        RoundedRectangle(cornerRadius: min(look.radius, 8), style: .continuous)
            .fill(look.palette.surface2)
            .frame(maxWidth: width ?? CGFloat.infinity, alignment: .leading)
            .frame(height: height)
            .opacity(reduceMotion ? 0.8 : (dim ? 0.5 : 1))
            .onAppear {
                if !reduceMotion {
                    withAnimation(Animation.easeInOut(duration: 1.2).repeatForever(autoreverses: true)) {
                        dim = true
                    }
                }
            }
            .accessibilityHidden(true)
    }
}

/// Nothing here yet: Atlas's eyes and one line.
public struct EmptyState: View {
    @Environment(\.look) private var look
    private let message: String
    private let eyes: EyesState

    public init(_ message: String, eyes: EyesState = .resting) {
        self.message = message
        self.eyes = eyes
    }

    public var body: some View {
        VStack(spacing: 16) {
            AtlasEyes(state: eyes, size: 72)
            Text(message)
                .font(look.body)
                .foregroundStyle(look.palette.ink2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .accessibilityElement(children: .combine)
    }
}
