import SwiftUI
import AtlasKit
import AtlasUI

// MARK: - The pen line

/// A slightly wavy pen stroke from left to right across the text it ticks off.
struct PenLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let y = rect.midY
        p.move(to: CGPoint(x: rect.minX, y: y + 1))
        p.addQuadCurve(to: CGPoint(x: rect.maxX, y: y - 1),
                       control: CGPoint(x: rect.midX, y: y + 3))
        return p
    }
}

// MARK: - A to-do row

/// One to-do: tick circle, text with the pen line, swipe right = Done, swipe left = Snooze, touch and hold = menu.
struct TodoRowView: View {
    let todo: Todo
    let isDone: Bool
    let detail: String?
    let enabled: Bool
    let onSetDone: (Bool) -> Void
    let onSnooze: () -> Void
    let onTomorrow: () -> Void
    let onEdit: (String) -> Void
    let onDelete: () -> Void

    @Environment(\.look) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offsetX: CGFloat = 0
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    private var spring: Animation? {
        return reduceMotion ? nil : Animation.spring(response: 0.45, dampingFraction: 0.8)
    }

    var body: some View {
        ZStack {
            swipeBackdrop
            rowContent
                .background(look.palette.page)
                .offset(x: offsetX)
                .simultaneousGesture(swipe)
        }
        .clipped()
        .overlay(alignment: .bottom) {
            Rectangle().fill(look.palette.line).frame(height: 1)
        }
        .contextMenu {
            Button {
                onSetDone(!isDone)
            } label: {
                Label(isDone ? "Not done" : "Done", systemImage: isDone ? "arrow.uturn.backward" : "checkmark")
            }
            .disabled(!enabled)
            if !isDone {
                Button {
                    onTomorrow()
                } label: {
                    Label("Tomorrow", systemImage: "sunrise")
                }
                .disabled(!enabled)
            }
            Button {
                draft = todo.text
                editing = true
                focused = true
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .disabled(!enabled)
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .disabled(!enabled)
        }
        .accessibilityAction(named: "Snooze 10 minutes") { if enabled { onSnooze() } }
        .accessibilityAction(named: "Tomorrow") { if enabled { onTomorrow() } }
        .accessibilityAction(named: "Delete") { if enabled { onDelete() } }
    }

    private var rowContent: some View {
        HStack(alignment: .center, spacing: 8) {
            Button {
                onSetDone(!isDone)
            } label: {
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24))
                    .foregroundStyle(isDone ? look.palette.accent : look.palette.ink2)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(!enabled)
            .accessibilityLabel(isDone ? "Mark \(todo.text) as not done" : "Mark \(todo.text) as done")

            VStack(alignment: .leading, spacing: 2) {
                if editing {
                    TextField("To-do", text: $draft)
                        .font(look.body)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit { commitEdit() }
                        .onAppear { focused = true }
                } else {
                    Text(todo.text)
                        .font(look.body)
                        .foregroundStyle(isDone ? look.palette.ink2 : look.palette.ink)
                        .overlay {
                            PenLine()
                                .trim(from: 0, to: isDone ? 1 : 0)
                                .stroke(look.palette.ink, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                                .animation(spring, value: isDone)
                        }
                }
                if let d = detail, !editing {
                    Text(d)
                        .font(look.caption)
                        .foregroundStyle(look.palette.ink2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private func commitEdit() {
        editing = false
        focused = false
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty && t != todo.text { onEdit(t) }
    }

    private var swipeBackdrop: some View {
        HStack {
            Label("Done", systemImage: "checkmark")
                .font(look.caption.weight(.semibold))
                .foregroundStyle(look.palette.ink)
                .padding(.leading, 16)
                .opacity(offsetX > 8 ? 1 : 0)
            Spacer(minLength: 0)
            Label("Snooze", systemImage: "clock")
                .font(look.caption.weight(.semibold))
                .foregroundStyle(look.palette.ink)
                .padding(.trailing, 16)
                .opacity(offsetX < -8 ? 1 : 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(offsetX > 0 ? look.palette.good.opacity(0.25) : look.palette.warn.opacity(0.25))
        .accessibilityHidden(true)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24)
            .onChanged { v in
                guard enabled, !editing else { return }
                let w = v.translation.width
                if abs(w) > abs(v.translation.height) * 1.5 {
                    offsetX = max(min(w, 120), -120)
                }
            }
            .onEnded { v in
                let w = v.translation.width
                let horizontal = abs(w) > abs(v.translation.height) * 1.5
                withAnimation(spring) { offsetX = 0 }
                guard enabled, !editing, horizontal else { return }
                if w > 80 {
                    if !isDone { onSetDone(true) }
                } else if w < -80 {
                    onSnooze()
                }
            }
    }
}

// MARK: - Needs you

/// "Atlas asks": a confirm with its buttons right there.
struct ConfirmCardView: View {
    let confirm: Confirm
    let enabled: Bool
    let busy: Bool
    let onChoose: (String) -> Void
    @Environment(\.look) private var look

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Atlas asks")
                .font(look.label)
                .foregroundStyle(look.needsYou)
            Text(confirm.title.isEmpty ? "Is that all right?" : confirm.title)
                .font(look.heading)
                .foregroundStyle(look.palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if let r = confirm.reply, !r.text.isEmpty {
                Text("\u{201C}\(r.text)\u{201D}")
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !confirm.detail.isEmpty {
                Text(confirm.detail)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                ForEach(HomeLogic.choices(for: confirm), id: \.choice) { c in
                    PillButton(c.label, style: c.primary ? .primary : .secondary) {
                        onChoose(c.choice)
                    }
                    .disabled(!enabled || busy)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(look.palette.surface, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
        .overlay(alignment: .leading) {
            Rectangle().fill(look.needsYou).frame(width: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: look.radius, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

/// An agent asks to use a tool. Plain Allow / Don't allow, or "Answer in Office" when it has questions.
struct PermissionCardView: View {
    let permission: Permission
    let enabled: Bool
    let busy: Bool
    let onChoose: (String) -> Void
    let onOffice: () -> Void
    @Environment(\.look) private var look

    private var headline: String {
        let who = permission.agent.isEmpty ? "An agent" : String(permission.agent.prefix(1)).uppercased() + String(permission.agent.dropFirst())
        if !permission.questions.isEmpty { return "\(who) has a question" }
        if !permission.summary.isEmpty { return "\(who) wants to: \(permission.summary)" }
        if !permission.tool.isEmpty { return "\(who) wants to use \(permission.tool)" }
        return "\(who) needs a yes or no"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Atlas asks")
                .font(look.label)
                .foregroundStyle(look.needsYou)
            Text(headline)
                .font(look.heading)
                .foregroundStyle(look.palette.ink)
                .fixedSize(horizontal: false, vertical: true)
            if !permission.project.isEmpty {
                Text(permission.project)
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
            }
            if permission.questions.isEmpty && !permission.detail.isEmpty {
                Text(permission.detail)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
                    .lineLimit(4)
            }
            HStack(spacing: 8) {
                if permission.questions.isEmpty {
                    PillButton("Allow", style: .primary) { onChoose("allow") }
                        .disabled(!enabled || busy)
                    PillButton("Don't allow", style: .secondary) { onChoose("deny") }
                        .disabled(!enabled || busy)
                } else {
                    PillButton("Answer in Office", style: .primary) { onOffice() }
                        .disabled(!enabled)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(look.palette.surface, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
        .overlay(alignment: .leading) {
            Rectangle().fill(look.needsYou).frame(width: 3)
        }
        .clipShape(RoundedRectangle(cornerRadius: look.radius, style: .continuous))
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Timers and tiles

/// A running timer with a live countdown.
struct TimerRowView: View {
    let timer: AtlasTimer
    let enabled: Bool
    let onCancel: () -> Void
    @Environment(\.look) private var look

    var body: some View {
        let start = Date()
        let end = max(Date(timeIntervalSince1970: timer.firesAt), start)
        AtlasRow(timer.label.isEmpty ? "Timer" : timer.label) {
            HStack(spacing: 8) {
                Text(timerInterval: start...end, countsDown: true)
                    .font(look.body.monospacedDigit())
                    .foregroundStyle(look.palette.ink)
                    .multilineTextAlignment(.trailing)
                Button("Cancel") { onCancel() }
                    .font(look.body)
                    .foregroundStyle(look.palette.accent)
                    .frame(minWidth: 44, minHeight: 44)
                    .disabled(!enabled)
            }
        }
    }
}

/// A "Also today" tile: a title, one line, and a tap.
struct TileButton: View {
    let title: String
    let line: String
    let action: () -> Void
    @Environment(\.look) private var look

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(look.label)
                    .foregroundStyle(look.palette.ink2)
                Text(line)
                    .font(look.body)
                    .foregroundStyle(look.palette.ink)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .leading)
            .background(look.palette.surface, in: RoundedRectangle(cornerRadius: look.radius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: look.radius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(line)")
    }
}
