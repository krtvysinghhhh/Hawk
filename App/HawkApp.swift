import SwiftUI
import HawkCore
import HawkUI
import HawkPlayback
import HawkStats
import HawkSources
import UIKit

@MainActor private final class BackgroundCompletion {
    private var action: (() -> Void)?
    init(_ action: @escaping () -> Void) { self.action = action }
    func finish() { let saved = action; action = nil; saved?() }
}

@MainActor final class HawkApplicationDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        let completion = BackgroundCompletion(completionHandler)
        HawkBackgroundDownloads.handleEvents(identifier: identifier) {
            Task { @MainActor in completion.finish() }
        }
    }
}

@main
struct HawkApp: App {
    @UIApplicationDelegateAdaptor(HawkApplicationDelegate.self) private var applicationDelegate
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("hawk_appearance_mode") private var appearanceModeRaw: String = AppearanceMode.system.rawValue

    init() {
        // Configure native iOS navigation & tab bar dynamic styling
        HawkTheme.configureSystemAppearance()

        // Initialize background audio engine
        _ = HawkAudioEngine.shared
    }

    private var activeColorScheme: ColorScheme? {
        (AppearanceMode(rawValue: appearanceModeRaw) ?? .system).colorScheme
    }

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .preferredColorScheme(activeColorScheme)
                .onOpenURL { url in
                    // Handle incoming custom URL schemes (com.hawk.music or Google OAuth callback)
                    _ = url
                }
                .onChange(of: scenePhase) { _, phase in
                    if phase != .active {
                        Task {
                            await PlaybackCoordinator.shared.persistSession()
                            await ListeningStatsRecorder.shared.flush()
                        }
                    }
                }
        }
    }
}
