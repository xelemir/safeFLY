//
//  safeFLYApp.swift
//  safeFLY
//
//  Created by Jan Grüttefien on 17.11.25.
//

import SwiftUI

@main
struct safeFLYApp: App {
    var body: some Scene {
        WindowGroup {
            // Plain SF Pro everywhere, as in TimeSpent: no app-wide rounded design.
            MainTabView()
        }
    }
}
