//
//  TacTechWatchApp.swift
//  TacTechWatch Watch App
//
//  Created by Shahryar Alam on 01/12/2026.
//

import SwiftUI

@main
struct TacTechWatch_Watch_AppApp: App {
    init() {
        WatchSessionManager.shared.activate()
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
