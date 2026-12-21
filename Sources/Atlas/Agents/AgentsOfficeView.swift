import SwiftUI
import AtlasKit
import AtlasUI

/// The Office: the 3D building from the desktop app, in SceneKit. Each running agent walks to where it belongs: its
/// desk while working, the boardroom when it needs you, the lounge, coffee bar or game room when free, out of the door
/// when done. Pinch to zoom; two fingers turn the room here (one finger scrolls the page), and the full-screen button
/// opens it edge to edge, where one finger turns it. Tap a character to open that agent. Under it: the summary line
/// and the list of running agents. Drawing stops when the screen is not showing, and everyone stands still under
/// Reduce Motion.
struct AgentsOfficeView: View {
    let onOpen: (AgentTarget) -> Void

    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var seating = OfficeSeating()
    @State private var visible = false
    @State private var full = false

    var body: some View {
        let floor = currentFloor()
        let animate = Office3D.shouldAnimate(visible: visible && !full, active: scenePhase == .active, reduceMotion: reduceMotion)
        AtlasPage {
            if !model.online {
                Text(model.notice == .connecting ? LinkWords.connecting : "Can't reach your laptop. What was last seen shows here.")
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
            }
            ZStack(alignment: .topTrailing) {
                if full {
                    // One building at a time: the full-screen one is showing.
                    Rectangle().fill(Color.clear)
                } else {
                    Office3DView(desks: floor.desks, dark: scheme == .dark, animate: animate, reduceMotion: reduceMotion,
                                 fullscreen: false, boardBig: board(floor).big, boardSmall: board(floor).small,
                                 onPick: { id in openDesk(id) })
                        .accessibilityHidden(true)
                }
                Button { full = true } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(look.palette.ink)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(look.palette.surface))
                }
                .buttonStyle(.plain)
                .padding(10)
                .accessibilityLabel("Open the office full screen")
            }
            .frame(maxWidth: .infinity)
            .frame(height: 380)
            .clipShape(RoundedRectangle(cornerRadius: look.radius, style: .continuous))

            Text("Two fingers turn the room, pinch zooms. Full screen turns with one finger.")
                .font(look.caption)
                .foregroundStyle(look.palette.ink2)
            Text(OfficeLogic.summary(floor))
                .font(look.body)
                .foregroundStyle(look.palette.ink2)
            ForEach(floor.desks, id: \.id) { d in
                Button { open(d) } label: { AgentRunningRow(agent: d.agent) }
                    .buttonStyle(.plain)
            }
        }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .fullScreenCover(isPresented: $full) {
            AgentsOfficeFullScreen(model: model, seating: seating, onClose: { full = false }, onPick: { id in
                full = false
                openDesk(id)
            })
        }
    }

    private func board(_ floor: OfficeFloor) -> (big: String, small: String) {
        AgentsOfficeBoard.lines(floor)
    }

    private func currentFloor(now: Double = Date().timeIntervalSince1970) -> OfficeFloor {
        seating.arrange(agents: model.state.agents, permissions: model.state.permissions, now: now)
    }

    private func openDesk(_ id: String) {
        if let d = currentFloor().desks.first(where: { $0.id == id }) { open(d) }
    }

    private func open(_ d: OfficeDesk) {
        onOpen(AgentTarget(id: d.agent.id, agent: d.agent.agent, project: d.agent.project, pane: .chat))
    }
}

enum AgentsOfficeBoard {
    /// What the boardroom screen says: the summary line and how many are on the floor. Real numbers only.
    static func lines(_ floor: OfficeFloor) -> (big: String, small: String) {
        let n = floor.desks.count
        return (OfficeLogic.summary(floor), n == 0 ? "Atlas is hosting" : "\(n) on the floor")
    }
}

/// The office edge to edge. One finger turns the room; pinch zooms; the cross closes it.
struct AgentsOfficeFullScreen: View {
    let model: AtlasModel
    let seating: OfficeSeating
    let onClose: () -> Void
    let onPick: (String) -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let floor = seating.arrange(agents: model.state.agents, permissions: model.state.permissions,
                                    now: Date().timeIntervalSince1970)
        let lines = AgentsOfficeBoard.lines(floor)
        ZStack(alignment: .topTrailing) {
            Office3DView(desks: floor.desks, dark: scheme == .dark, animate: scenePhase == .active && !reduceMotion,
                         reduceMotion: reduceMotion, fullscreen: true, boardBig: lines.big, boardSmall: lines.small,
                         onPick: onPick)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .frame(width: 44, height: 44)
                    .background(Circle().fill(Color(.secondarySystemBackground)))
            }
            .buttonStyle(.plain)
            .padding(14)
            .accessibilityLabel("Close the full-screen office")
        }
        .background(Color(.systemBackground))
    }
}
