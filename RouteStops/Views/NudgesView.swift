import SwiftUI

/// Idea 3, as push notifications instead of texts: one suggestion per time window, picked ahead of time.
struct NudgesView: View {
    @Environment(TripPlanner.self) private var planner
    @EnvironmentObject private var location: LocationProvider
    @State private var enabledWindows: Set<String> = Set(NudgeWindow.defaults.map(\.id))
    @State private var categories: Set<PlaceCategory> = [.coffee, .dessert, .food]
    @State private var pending = 0
    @State private var status: String?
    @State private var isWorking = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(NudgeWindow.defaults) { window in
                        Toggle(window.label, isOn: binding(for: window.id, in: $enabledWindows))
                    }
                } header: {
                    Text("When")
                } footer: {
                    Text("One suggestion per window, for a place that's open when you'd get there.")
                }

                Section("What") {
                    ForEach(PlaceCategory.allCases) { category in
                        Toggle(isOn: binding(for: category, in: $categories)) {
                            Label(category.title, systemImage: category.symbol)
                        }
                    }
                }

                Section {
                    Button {
                        Task { await schedule() }
                    } label: {
                        Label("Schedule the next 7 days", systemImage: "calendar.badge.clock")
                    }
                    .disabled(isWorking || enabledWindows.isEmpty || categories.isEmpty)

                    Button(role: .destructive) {
                        Task {
                            await NudgeScheduler.cancelAll()
                            await refreshPending()
                            status = "All nudges cancelled."
                        }
                    } label: {
                        Label("Cancel all nudges", systemImage: "bell.slash")
                    }
                    .disabled(pending == 0)
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(pending) nudges scheduled. At 3 a day that's about 90 a month, under the 100 cap.")
                        if let status { Text(status) }
                    }
                }
            }
            .navigationTitle("Nudges")
            .task { await refreshPending() }
        }
    }

    private func schedule() async {
        isWorking = true
        defer { isWorking = false }
        guard await NudgeScheduler.requestPermission() else {
            status = "Notifications are off. Turn them on in Settings to get nudges."
            return
        }
        let windows = NudgeWindow.defaults.filter { enabledWindows.contains($0.id) }
        let count = await NudgeScheduler.scheduleWeek(
            windows: windows, places: planner.places, origin: location.origin, mode: planner.mode,
            saved: planner.savedPlaceIDs, categories: categories)
        await refreshPending()
        status = count == 0
            ? "Nothing good is open in those windows near you."
            : "Scheduled \(count) nudges."
    }

    private func refreshPending() async {
        pending = await NudgeScheduler.pendingCount()
    }

    private func binding<T: Hashable>(for value: T, in set: Binding<Set<T>>) -> Binding<Bool> {
        Binding(
            get: { set.wrappedValue.contains(value) },
            set: { isOn in
                if isOn { set.wrappedValue.insert(value) } else { set.wrappedValue.remove(value) }
            }
        )
    }
}
