import SwiftUI
import AtlasKit
import AtlasUI

/// The Office: the 3D room from the desktop app, in SceneKit. Each running agent sits at a desk, doing what
/// it is doing. Drag to turn the room, pinch to zoom; tap a character or desk to open that agent. Under it:
/// the summary line and the list of running agents. Drawing stops when the screen is not showing, and the
/// room holds still under Reduce Motion.
struct AgentsOfficeView: View {
    let onOpen: (AgentTarget) -> Void

    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var seating = OfficeSeating()
    @State private var visible = false

    var body: some View {
        let floor = currentFloor()
        let animate = Office3D.shouldAnimate(visible: visible, active: scenePhase == .active, reduceMotion: reduceMotion)
        AtlasPage {
            if !model.online {
                Text("Can't reach your laptop. What was last seen shows here.")
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
            }
            Office3DView(desks: floor.desks, dark: scheme == .dark, animate: animate, onPick: { slot in
                let desks = currentFloor().desks
                if slot < desks.count { open(desks[slot]) }
            })
            .frame(maxWidth: .infinity)
            .frame(height: 380)
            .clipShape(RoundedRectangle(cornerRadius: look.radius, style: .continuous))
            .accessibilityHidden(true)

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
    }

    private func currentFloor(now: Double = Date().timeIntervalSince1970) -> OfficeFloor {
        seating.arrange(agents: model.state.agents, permissions: model.state.permissions, now: now)
    }

    private func open(_ d: OfficeDesk) {
        onOpen(AgentTarget(id: d.agent.id, agent: d.agent.agent, project: d.agent.project, pane: .chat))
    }
}
