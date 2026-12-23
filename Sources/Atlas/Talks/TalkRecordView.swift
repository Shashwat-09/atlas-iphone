import SwiftUI
import UIKit
import AtlasKit
import AtlasUI

/// The recording page: the time, a calm level line, Mark, Pause and Stop. Leaving it doesn't stop the recording.
struct TalkRecordView: View {
    @Environment(AtlasModel.self) private var model
    @Environment(AppRouter.self) private var router
    @Environment(\.look) private var look
    @Environment(\.scenePhase) private var scenePhase

    /// The one line about telling people, only until it was read once.
    @State private var firstTime = !TalkRecorder.ruleRead
    @State private var justMarked = false

    private var recorder: TalkRecorder { return TalkRecorder.shared }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Record a talk") { router.back() }
            if recorder.isOn {
                running
            } else if let id = recorder.stopped {
                AtlasPage(bottomInset: 24) { saved(id) }
            } else {
                AtlasPage(bottomInset: 24) { ready }
            }
        }
        .background(look.palette.page.ignoresSafeArea())
        .foregroundStyle(look.palette.ink)
        .onAppear { recorder.watched = scenePhase == .active }
        .onChange(of: scenePhase) { _, phase in recorder.watched = phase == .active }
        .onDisappear {
            recorder.watched = false
            recorder.pageClosed()
        }
    }

    // MARK: Before

    private var ready: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Put your iPhone on the table, near the people who talk. It goes on with the screen off.")
                .font(look.body)
                .foregroundStyle(look.palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if firstTime {
                Text(TalkWords.tellPeople)
                    .font(look.body.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(16)
                    .talkCard(look)
            }
            if recorder.micRefused {
                Text("Atlas may not use the microphone. Allow it in iPhone Settings.")
                    .font(look.body)
                    .fixedSize(horizontal: false, vertical: true)
                TalkBigButton(title: "Open iPhone Settings", icon: "gearshape") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
            }
            noteLine
            TalkBigButton(title: "Start recording", icon: "mic", filled: true) {
                Task { await recorder.start() }
            }
            .disabled(recorder.starting)
        }
        .padding(.top, 12)
    }

    @ViewBuilder
    private var noteLine: some View {
        if let n = recorder.note {
            Text(n)
                .font(look.body)
                .foregroundStyle(look.needsYou)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: While it runs

    private var running: some View {
        VStack(spacing: 20) {
            Spacer(minLength: 0)
            TalkBigClock()
            HStack(spacing: 8) {
                Image(systemName: recorder.flow.phase == .recording ? "circle.fill" : "pause.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(recorder.flow.phase == .recording ? look.palette.bad : look.palette.ink2)
                    .accessibilityHidden(true)
                Text(stateLine)
                    .font(look.body)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            TalkLevelLine()
                .frame(height: 72)
            Text(markLine)
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
            noteLine
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                TalkBigButton(title: "Mark", icon: "flag") { mark() }
                    .disabled(recorder.flow.phase != .recording)
                    .accessibilityHint("Remembers this moment in the notes")
                if recorder.flow.phase == .recording {
                    TalkBigButton(title: "Pause", icon: "pause") { recorder.pause() }
                } else {
                    TalkBigButton(title: "Go on", icon: "mic") { recorder.goOn() }
                }
            }
            TalkBigButton(title: "Stop", icon: "stop.fill", filled: true) { recorder.stop() }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var stateLine: String {
        switch recorder.flow.phase {
        case .cut: return "Paused. A call or another app has the microphone."
        case .idle, .recording, .paused: return TalkEntry.stateWord(recorder.flow.phase)
        }
    }

    private var markLine: String {
        if justMarked { return "Marked" }
        if recorder.marks == 0 { return " " }
        return recorder.marks == 1 ? "1 moment marked" : "\(recorder.marks) moments marked"
    }

    private func mark() {
        recorder.mark()
        justMarked = true
        AccessibilityNotification.Announcement("Marked").post()
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            justMarked = false
        }
    }

    // MARK: After

    private func saved(_ id: String) -> some View {
        let talk = TalkKeeper.shared.talk(id)
        return VStack(alignment: .leading, spacing: 20) {
            Text(talk == nil ? "Your laptop has it" : "Saved on this iPhone")
                .font(look.title)
                .accessibilityAddTraits(.isHeader)
            if let t = talk {
                Text(TalkWords.length(t.sound) + ". " + TalkWords.detail(t, online: model.online, key: model.account?.laptopKey))
                    .font(look.body)
                    .foregroundStyle(look.palette.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            noteLine
            Text("Your laptop makes the notes. They show in Talks when they are ready.")
                .font(look.body)
                .foregroundStyle(look.palette.ink2)
                .fixedSize(horizontal: false, vertical: true)
            TalkBigButton(title: "See your talks", icon: "list.bullet", filled: true) {
                router.back()
                router.openTalks()
            }
        }
        .padding(.top, 12)
    }
}

private struct TalkBigClock: View {
    var body: some View {
        Text(TalkWords.clock(TalkRecorder.shared.seconds))
            .font(.system(size: 76, weight: .light))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .accessibilityLabel("Recorded so far")
            .accessibilityValue(TalkWords.length(TalkRecorder.shared.seconds))
    }
}

/// How loud it is, as one soft line around the middle.
private struct TalkLevelLine: View {
    @Environment(\.look) private var look
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let on = TalkRecorder.shared.flow.phase == .recording
        let values = TalkRecorder.shared.levels.values
        Canvas { context, size in
            guard values.count > 1 else { return }
            let step = size.width / CGFloat(values.count - 1)
            let mid = size.height / 2
            func y(_ i: Int) -> CGFloat {
                return mid - CGFloat(values[i]) * (mid - 2) * (i % 2 == 0 ? 1 : -1)
            }
            var path = Path()
            path.move(to: CGPoint(x: 0, y: y(0)))
            for i in 1..<values.count {
                let x0 = CGFloat(i - 1) * step
                let x1 = CGFloat(i) * step
                path.addCurve(to: CGPoint(x: x1, y: y(i)),
                              control1: CGPoint(x: (x0 + x1) / 2, y: y(i - 1)),
                              control2: CGPoint(x: (x0 + x1) / 2, y: y(i)))
            }
            context.stroke(path, with: .color(on ? look.palette.ink : look.palette.ink2),
                           style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .opacity(reduceMotion ? 0.6 : 1)
        .accessibilityHidden(true)
    }
}
