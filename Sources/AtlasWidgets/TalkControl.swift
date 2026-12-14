// TalkControl.swift
// Control Center, Lock Screen and Action button: one tap and Atlas listens.

import SwiftUI
import WidgetKit
import AppIntents
import AtlasUI

struct TalkControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "AtlasTalkControl") {
            ControlWidgetButton(action: TalkToAtlasIntent()) {
                Label("Talk to Atlas", systemImage: "waveform")
            }
        }
        .displayName("Talk to Atlas")
        .description("Open Atlas and start listening.")
    }
}
