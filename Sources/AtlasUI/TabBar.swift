// TabBar.swift
// The glass tab bar: the only glass in Atlas. Press a tab and slide to another without lifting: the lens follows on a
// spring, a selection tick plays for each tab passed, and letting go opens the tab you are on. Tabs only switch pages.
// Reduce Transparency draws it solid. It shrinks while the keyboard is up.

import SwiftUI
import UIKit

public struct AtlasTab: Identifiable, Hashable {
    public let id: String
    public let label: String
    /// An SF Symbol name.
    public let systemImage: String

    public init(id: String, label: String, systemImage: String) {
        self.id = id
        self.label = label
        self.systemImage = systemImage
    }
}

public struct GlassTabBar: View {
    private let tabs: [AtlasTab]
    @Binding private var selection: String

    @Environment(\.look) private var look
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// While a finger is down: its x position inside the bar. Resets by itself if the touch is cancelled.
    @GestureState private var touchX: CGFloat? = nil
    @State private var lastHover: Int? = nil
    @State private var keyboardUp = false

    public init(tabs: [AtlasTab], selection: Binding<String>) {
        self.tabs = tabs
        self._selection = selection
    }

    private let pad: CGFloat = 5

    private var selectedIndex: Int {
        return tabs.firstIndex(where: { $0.id == selection }) ?? 0
    }

    private func index(forX x: CGFloat, itemWidth: CGFloat) -> Int {
        guard !tabs.isEmpty, itemWidth > 0 else { return 0 }
        let raw = Int(((x - pad) / itemWidth).rounded(.down))
        return min(max(raw, 0), tabs.count - 1)
    }

    private var barHeight: CGFloat { return keyboardUp ? 54 : 66 }

    private var cornerRadius: CGFloat {
        switch look.theme {
        case .notebook: return 20
        case .halo: return barHeight / 2
        case .native: return 26
        case .quiet: return 14
        }
    }

    public var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width, keyboardUp ? 300 : 440)
            bar(width: width)
                .frame(maxWidth: .infinity)
        }
        .frame(height: barHeight)
        .animation(reduceMotion ? nil : Animation.spring(response: 0.4, dampingFraction: 0.8), value: keyboardUp)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardUp = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardUp = false
        }
        .accessibilityElement(children: .contain)
    }

    private func bar(width: CGFloat) -> some View {
        let count = max(tabs.count, 1)
        let itemWidth = (width - pad * 2) / CGFloat(count)
        let itemHeight = barHeight - pad * 2
        let pressed = touchX != nil
        let shown: Int = {
            if let x = touchX { return index(forX: x, itemWidth: itemWidth) }
            return selectedIndex
        }()

        return ZStack(alignment: .leading) {
            lens(width: itemWidth, height: itemHeight, pressed: pressed)
                .offset(x: CGFloat(shown) * itemWidth)
                .animation(reduceMotion ? nil : Animation.spring(response: 0.35, dampingFraction: 0.68), value: shown)
            HStack(spacing: 0) {
                ForEach(Array(tabs.enumerated()), id: \.offset) { pair in
                    tabItem(pair.element, index: pair.offset, hot: pressed && shown == pair.offset, height: itemHeight)
                        .frame(width: itemWidth, height: itemHeight)
                }
            }
        }
        .padding(pad)
        .frame(width: width, height: barHeight)
        .background { barBackground }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($touchX) { value, state, _ in
                    state = value.location.x
                }
                .onChanged { value in
                    let i = index(forX: value.location.x, itemWidth: itemWidth)
                    if lastHover == nil {
                        Haptics.prepareForTouch()
                        lastHover = selectedIndex
                    }
                    if lastHover != i {
                        lastHover = i
                        Haptics.tabTick()
                    }
                }
                .onEnded { value in
                    let i = index(forX: value.location.x, itemWidth: itemWidth)
                    lastHover = nil
                    if tabs.indices.contains(i) { selection = tabs[i].id }
                }
        )
    }

    // MARK: Parts

    @ViewBuilder
    private var barBackground: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if reduceTransparency {
            shape
                .fill(look.palette.surface)
                .overlay(shape.strokeBorder(look.palette.line, lineWidth: 1))
        } else {
            shape
                .fill(.ultraThinMaterial)
                .overlay(shape.fill(look.palette.page.opacity(0.35)))
                .overlay(shape.strokeBorder(look.palette.line, lineWidth: 0.5))
                .shadow(color: Color.black.opacity(look.palette.isDark ? 0.5 : 0.12), radius: 14, x: 0, y: 6)
        }
    }

    /// The selection lens that follows your thumb. Notebook shows it only while pressed (its tabs are paper).
    @ViewBuilder
    private func lens(width: CGFloat, height: CGFloat, pressed: Bool) -> some View {
        let r = max(cornerRadius - pad, 8)
        let shape = RoundedRectangle(cornerRadius: r, style: .continuous)
        switch look.theme {
        case .quiet:
            shape
                .strokeBorder(look.palette.ink2, lineWidth: 1)
                .frame(width: width, height: height)
                .scaleEffect(pressed ? 1.05 : 1)
        case .notebook:
            shape
                .fill(look.palette.surface2)
                .frame(width: width, height: height)
                .scaleEffect(pressed ? 1.06 : 1)
                .opacity(pressed ? 1 : 0)
        default:
            shape
                .fill(look.palette.surface2)
                .frame(width: width, height: height)
                .scaleEffect(pressed ? 1.06 : 1)
        }
    }

    @ViewBuilder
    private func tabItem(_ tab: AtlasTab, index: Int, hot: Bool, height: CGFloat) -> some View {
        let isOn = tab.id == selection
        let traits: AccessibilityTraits = isOn ? [.isButton, .isSelected] : [.isButton]
        Group {
            if look.theme == .notebook {
                notebookItem(tab, index: index, isOn: isOn, hot: hot)
            } else {
                plainItem(tab, isOn: isOn, hot: hot)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.label)
        .accessibilityAddTraits(traits)
        .accessibilityAction {
            selection = tab.id
            Haptics.tabTick()
        }
    }

    private func itemContent(_ tab: AtlasTab, color: Color, hot: Bool) -> some View {
        VStack(spacing: 2) {
            Image(systemName: tab.systemImage)
                .font(.system(size: 20, weight: .medium))
                .scaleEffect(hot ? 1.18 : 1)
                .animation(reduceMotion ? nil : Animation.spring(response: 0.3, dampingFraction: 0.55), value: hot)
            if !keyboardUp {
                Text(tab.label)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .foregroundStyle(color)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func plainItem(_ tab: AtlasTab, isOn: Bool, hot: Bool) -> some View {
        let onColor: Color = look.theme == .native ? look.palette.accent : look.palette.ink
        return itemContent(tab, color: (isOn || hot) ? onColor : look.palette.ink2, hot: hot)
    }

    /// Notebook: coloured paper index tabs inside the glass (phone-glass.css 52-67).
    private func notebookItem(_ tab: AtlasTab, index: Int, isOn: Bool, hot: Bool) -> some View {
        let c = notebookIndexColors[index % notebookIndexColors.count]
        let dark = look.palette.isDark
        let paper: Color
        let ink: Color
        let edge: Color
        let edgeAtTop: Bool
        let edgeVisible: Bool
        if dark {
            paper = isOn ? c.bright : Color(atlasHex: 0x1C1C1E)
            ink = isOn ? Color(atlasHex: 0x000000) : Color(atlasHex: 0xEBEBF5)
            edge = c.bright
            edgeAtTop = true
            edgeVisible = !isOn
        } else {
            paper = isOn ? look.palette.page : c.light
            ink = Color(atlasHex: 0x141414)
            edge = c.light
            edgeAtTop = false
            edgeVisible = isOn
        }
        let tabShape = UnevenRoundedRectangle(topLeadingRadius: 13, bottomLeadingRadius: 15,
                                              bottomTrailingRadius: 15, topTrailingRadius: 13,
                                              style: .continuous)
        return itemContent(tab, color: ink, hot: hot)
            .background(paper, in: tabShape)
            .overlay(alignment: edgeAtTop ? .top : .bottom) {
                Rectangle()
                    .fill(edge)
                    .frame(height: edgeAtTop ? 3 : 4)
                    .opacity(edgeVisible ? 1 : 0)
            }
            .clipShape(tabShape)
            .padding(.horizontal, 2)
    }
}

public extension View {
    /// Floats the glass tab bar above the bottom safe area. Content below it should leave room
    /// (`AtlasPage` does this and scrolls under the bar).
    func atlasTabBar(tabs: [AtlasTab], selection: Binding<String>) -> some View {
        overlay(alignment: .bottom) {
            GlassTabBar(tabs: tabs, selection: selection)
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
        }
    }
}
