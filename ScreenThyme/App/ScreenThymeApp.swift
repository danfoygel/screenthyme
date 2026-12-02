import BackgroundTasks
import BugFilerUI
import CloudKit
import SwiftUI
import UIKit
import UserNotifications

@main
struct ScreenThymeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(AppModel.shared)
                .bugFiler(AppModel.shared.bugFiler)
                .task { await AppModel.shared.launched() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await AppModel.shared.launched() }
            } else if phase == .background {
                // Before the link closes, so a parent's phone hears of it.
                AppModel.shared.lockParentControls()
                // Locking the phone sends the app here too: the next policy change asks for Face ID again.
                AppModel.shared.lockPolicyEdits()
                // iOS suspends the sockets anyway; closing them lets the other phone notice at once. A kid phone
                // keeps Bluetooth, which a parent's phone dialing wakes.
                AppModel.shared.nearbyEnteredBackground()
                if AppModel.shared.isKid {
                    // Counts the time the kid spent looking at the app.
                    EnergyMeter.record(.app, isCallback: false)
                }
            }
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // The screen map's UI test (ScreenTour): no animations to wait out after each tap.
        if ProcessInfo.processInfo.arguments.contains("-screenTour") { UIView.setAnimationsEnabled(false) }
        BackgroundRefresh.register()
        UNUserNotificationCenter.current().delegate = self
        application.registerForRemoteNotifications()
        if SharedConfig.load().role == .kid {
            // A relaunch for a geofence crossing or a visit has no scene: pick the event up here.
            PlaceWatcher.shared.start()
            // Any background launch (Bluetooth's included, by `BluetoothRadio.restoreIdentifier`): be reachable
            // nearby. A launch into the foreground starts the link when the scene does.
            if application.applicationState == .background { AppModel.shared.updateNearby(background: true) }
        }
        return true
    }

    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    /// The same token serves CloudKit's pushes and bug reports' (`AppModel.setBugReportPush`).
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        AppModel.shared.setBugReportPush(deviceToken: deviceToken)
    }

    func application(_ application: UIApplication,
                     didReceiveRemoteNotification userInfo: [AnyHashable: Any]) async -> UIBackgroundFetchResult {
        await AppModel.shared.handlePush()
        return .newData
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

/// Receives CloudKit share invitations (the family invite link).
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let metadata = connectionOptions.cloudKitShareMetadata {
            accept(metadata)
        }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        accept(cloudKitShareMetadata)
    }

    private func accept(_ metadata: CKShare.Metadata) {
        Task { await AppModel.shared.acceptShare(metadata) }
    }
}

/// Opportunistic wake-ups: kids flush and send a heartbeat; parents fetch (PLAN.md §4.7).
enum BackgroundRefresh {
    static let identifier = "com.danfoygel.screenthyme.refresh"

    static func register() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            schedule()
            nonisolated(unsafe) let task = task
            let work = Task { @MainActor in
                await AppModel.shared.backgroundRefresh()
                task.setTaskCompleted(success: true)
            }
            task.expirationHandler = { work.cancel() }
        }
    }

    static func schedule() {
        schedule(at: Date(timeIntervalSinceNow: 30 * 60))
    }

    /// Replaces the pending request, so a sooner check (`notifyHealthIssues`' second look) comes first; once it runs,
    /// the handler schedules the usual one again.
    static func schedule(at date: Date) {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = date
        try? BGTaskScheduler.shared.submit(request)
    }
}
