import SwiftUI
import AtlasKit
import AtlasUI

/// The Office: a little pixel room where each running agent sits at a desk, doing what it is doing. It is
/// the 2D office from the desktop app. Tap a desk to open that agent. The animation stops when the screen
/// is not showing, and holds still under Reduce Motion.
struct AgentsOfficeView: View {
    let onOpen: (AgentTarget) -> Void

    @Environment(AtlasModel.self) private var model
    @Environment(\.look) private var look
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var seating = OfficeSeating()
    @State private var width: CGFloat = 0

    var body: some View {
        let floor = currentFloor()
        let layout = OfficeLayout(desks: floor.desks.count)
        let scale = OfficeLayout.scale(forWidth: Double(max(width, 128)))
        let paused = scenePhase != .active || reduceMotion
        AtlasPage {
            if !model.online {
                Text("Can't reach your laptop. What was last seen shows here.")
                    .font(look.caption)
                    .foregroundStyle(look.palette.ink2)
            }
            TimelineView(.animation(minimumInterval: 1.0 / 12.0, paused: paused)) { timeline in
                Canvas { context, size in
                    let now = timeline.date
                    let hour = Calendar.current.component(.hour, from: now)
                    let live = currentFloor(now: now.timeIntervalSince1970)
                    OfficePainter(floor: live, layout: OfficeLayout(desks: live.desks.count), dark: scheme == .dark,
                                  time: reduceMotion ? 0 : now.timeIntervalSinceReferenceDate,
                                  moving: !reduceMotion, hour: hour).paint(&context, size: size)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: CGFloat(layout.height * scale))
            .onGeometryChange(for: CGFloat.self, of: { proxy in proxy.size.width }, action: { w in width = w })
            .gesture(SpatialTapGesture().onEnded { tap in pick(at: tap.location) })
            .accessibilityHidden(true)

            Text(OfficeLogic.summary(floor))
                .font(look.body)
                .foregroundStyle(look.palette.ink2)
            ForEach(floor.desks, id: \.id) { d in
                Button { open(d) } label: { AgentRunningRow(agent: d.agent) }
                    .buttonStyle(.plain)
            }
        }
    }

    private func currentFloor(now: Double = Date().timeIntervalSince1970) -> OfficeFloor {
        seating.arrange(agents: model.state.agents, permissions: model.state.permissions, now: now)
    }

    private func open(_ d: OfficeDesk) {
        onOpen(AgentTarget(id: d.agent.id, agent: d.agent.agent, project: d.agent.project, pane: .chat))
    }

    private func pick(at point: CGPoint) {
        let floor = currentFloor()
        let layout = OfficeLayout(desks: floor.desks.count)
        let (s, ox) = OfficePainter.metrics(width: width)
        let ax = Double((point.x - ox) / s)
        let ay = Double(point.y / s)
        if let slot = layout.slot(atX: ax, y: ay, desks: floor.desks.count) {
            open(floor.desks[slot])
        }
    }
}
