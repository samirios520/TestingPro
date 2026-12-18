//
//  TestingProApp.swift
//  TestingPro
//
//  Created by deepmindz_ios  on 18/12/26.
//

import SwiftUI
@main
struct TestingProApp: App {

    @StateObject private var model = AppModel.live()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            TodayView()
                .environmentObject(model)
                .task { await model.start() }
                .onChange(of: scenePhase) { phase in
                    if phase == .active { Task { await model.sync() } }
                }
        }
    }
}
