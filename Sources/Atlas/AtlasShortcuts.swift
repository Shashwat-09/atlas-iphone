// AtlasShortcuts.swift
// The Siri and Shortcuts phrases. Each one includes the app name. The intents live in AtlasUI (AtlasIntents.swift)
// so the widget extension can run them too, but the provider is here: only the app may declare one.

import AppIntents
import AtlasUI

struct AtlasShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AskAtlasIntent(),
                    phrases: ["Ask \(.applicationName)"],
                    shortTitle: "Ask Atlas",
                    systemImageName: "bubble.left")
        AppShortcut(intent: TalkToAtlasIntent(),
                    phrases: ["Talk to \(.applicationName)"],
                    shortTitle: "Talk to Atlas",
                    systemImageName: "waveform")
        AppShortcut(intent: AddTodoIntent(),
                    phrases: ["Add a to-do in \(.applicationName)"],
                    shortTitle: "Add a To-Do",
                    systemImageName: "checkmark.circle")
        AppShortcut(intent: SaveToAtlasIntent(),
                    phrases: ["Save to \(.applicationName)"],
                    shortTitle: "Save to Atlas",
                    systemImageName: "tray.and.arrow.down")
    }
}
