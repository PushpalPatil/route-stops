import SwiftUI
import UserNotifications

@main
struct RouteStopsApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var planner: TripPlanner = {
        let planner = TripPlanner()
        planner.loadBundledData()
        return planner
    }()
    @StateObject private var location = LocationProvider()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environment(planner)
                .environmentObject(location)
        }
    }
}

/// Shows nudges as banners even while the app is open, so the demo works on screen.
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }
}

struct ContentView: View {
    @Environment(TripPlanner.self) private var planner

    var body: some View {
        TabView {
            RouteView()
                .tabItem { Label("Route", systemImage: "point.topleft.down.to.point.bottomright.curvepath.fill") }
            NearbyView()
                .tabItem { Label("Nearby", systemImage: "location.fill") }
            NudgesView()
                .tabItem { Label("Nudges", systemImage: "bell.badge.fill") }
        }
        .tint(Palette.green)
        .alert("Something went wrong", isPresented: Binding(
            get: { planner.loadError != nil },
            set: { if !$0 { planner.loadError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(planner.loadError ?? "")
        }
    }
}
