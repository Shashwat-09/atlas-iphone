import SwiftUI
import AtlasKit
import AtlasUI

/// "Record a talk" and "Talks", on Home and in the Library (Save). While a talk is recorded it shows the time.
struct TalkEntry: View {
    @Environment(AppRouter.self) private var router
    @Environment(\.look) private var look

    private var recorder: TalkRecorder { return TalkRecorder.shared }

    var body: some View {
        VStack(spacing: 0) {
            Button {
                TalkEntry.record(router)
            } label: {
                HStack(spacing: 14) {
                    Image(systemName: recorder.isOn ? "circle.fill" : "mic")
                        .font(.system(size: recorder.isOn ? 14 : 20))
                        .foregroundStyle(recorder.isOn ? look.palette.bad : look.palette.ink)
                        .frame(width: 28)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recorder.isOn ? TalkEntry.stateWord(recorder.flow.phase) : "Record a talk")
                            .font(look.body.weight(.semibold))
                            .foregroundStyle(look.palette.ink)
                        Text(recorder.isOn ? "Tap to see it" : "Get notes, to-dos and who said what")
                            .font(look.caption)
                            .foregroundStyle(look.palette.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if recorder.isOn { TalkRunningClock() }
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 68)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Rectangle().fill(look.palette.line).frame(height: 1)
            Button {
                router.openTalks()
            } label: {
                HStack(spacing: 8) {
                    Text("Talks")
                        .font(look.body)
                        .foregroundStyle(look.palette.ink)
                    Spacer(minLength: 8)
                    if TalkKeeper.shared.unsent > 0 {
                        Text("\(TalkKeeper.shared.unsent) not sent yet")
                            .font(look.caption)
                            .foregroundStyle(look.palette.ink2)
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 13))
                        .foregroundStyle(look.palette.ink2)
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .talkCard(look)
    }

    /// Opens the recording page and starts, except the first time: then the page says one thing first.
    static func record(_ router: AppRouter) {
        let r = TalkRecorder.shared
        router.openTalkRecorder()
        if r.isOn || !TalkRecorder.ruleRead { return }
        Task { await r.start() }
    }

    static func stateWord(_ p: TalkFlow.Phase) -> String {
        switch p {
        case .idle: return "Not recording"
        case .recording: return "Recording"
        case .paused, .cut: return "Paused"
        }
    }
}

/// The running time by itself, so the card around it isn't drawn again ten times a second.
struct TalkRunningClock: View {
    @Environment(\.look) private var look

    var body: some View {
        Text(TalkWords.clock(TalkRecorder.shared.seconds))
            .font(look.body.monospacedDigit())
            .foregroundStyle(look.palette.ink)
    }
}

/// A big solid button: filled for the one main thing on a page, outlined for the others.
struct TalkBigButton: View {
    let title: String
    let icon: String
    var filled = false
    let action: () -> Void
    @Environment(\.look) private var look
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).accessibilityHidden(true)
                Text(title)
            }
            .font(look.body.weight(.semibold))
            .foregroundStyle(filled ? look.palette.onAccent : look.palette.ink)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(filled ? look.palette.accent : look.palette.surface,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(filled ? Color.clear : look.palette.line, lineWidth: 1))
            .contentShape(Rectangle())
            .opacity(isEnabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
    }
}

extension View {
    /// The solid card of the Talks pages.
    func talkCard(_ look: Look) -> some View {
        self
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(look.palette.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(look.palette.line, lineWidth: 1))
    }
}

enum TalkTime {
    /// "Today, 3:40 PM", "12 Dec 2026, 3:40 PM"
    static func words(_ at: Double) -> String {
        let d = Date(timeIntervalSince1970: at)
        let time = d.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(d) { return "Today, " + time }
        if Calendar.current.isDateInYesterday(d) { return "Yesterday, " + time }
        return d.formatted(date: .abbreviated, time: .omitted) + ", " + time
    }

    /// What the laptop said, or a calm line.
    static func error(_ e: Error) -> String {
        guard let a = e as? AtlasError else { return "That didn't work. Try again." }
        switch a {
        case .laptop(let words): return words
        case .notConnected: return "Needs your laptop. Try again when it is on."
        case .timeout: return "Your laptop didn't answer. Try again."
        case .badReply, .http: return "That didn't work. Try again."
        }
    }
}
