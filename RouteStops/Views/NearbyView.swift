import SwiftUI

/// Idea 2: what's good, open and a few minutes away right now. Saved places rank first.
struct NearbyView: View {
    @Environment(TripPlanner.self) private var planner
    @EnvironmentObject private var location: LocationProvider
    @State private var savedOnly = false
    @State private var maxMinutes = 15
    @State private var now = Date()
    @State private var sentTestFor: String?

    private var nudges: [Nudge] {
        let all = NudgePicker.rank(places: planner.places, from: location.origin, at: now, mode: planner.mode,
                                   maxMinutes: maxMinutes, saved: planner.savedPlaceIDs)
        return savedOnly ? all.filter { planner.savedPlaceIDs.contains($0.place.id) } : all
    }

    var body: some View {
        @Bindable var planner = planner
        let nudges = self.nudges

        NavigationStack {
            List {
                Section {
                    Picker("Going by", selection: $planner.mode) {
                        ForEach(TravelMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.symbol).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    Stepper("Up to \(maxMinutes) min away", value: $maxMinutes, in: 5...30, step: 5)
                    Toggle("Saved places only", isOn: $savedOnly)
                } footer: {
                    Text(location.isUsingFallback
                         ? "Measuring from 16 Madison Square West until your location is available."
                         : "Measuring from your current location.")
                }

                Section("Open now and worth it") {
                    if nudges.isEmpty {
                        ContentUnavailableView(
                            savedOnly ? "No saved places nearby" : "Nothing open nearby",
                            systemImage: "moon.zzz",
                            description: Text(savedOnly
                                              ? "Tap the heart on a place to save it."
                                              : "Try a longer distance, or come back during opening hours.")
                        )
                    }
                    ForEach(nudges, id: \.place.id) { nudge in
                        NudgeRow(nudge: nudge,
                                 isSaved: planner.savedPlaceIDs.contains(nudge.place.id),
                                 onToggleSaved: { planner.toggleSaved(nudge.place.id) })
                            .swipeActions(edge: .trailing) {
                                Button {
                                    Task { await sendTest(nudge) }
                                } label: {
                                    Label("Nudge me", systemImage: "bell")
                                }
                                .tint(.orange)
                            }
                    }
                }
            }
            .navigationTitle("Nearby")
            .toolbar {
                if let top = nudges.first {
                    Button {
                        Task { await sendTest(top) }
                    } label: {
                        Label("Send a test nudge", systemImage: sentTestFor == top.place.id ? "bell.badge.fill" : "bell")
                    }
                }
            }
            .refreshable {
                now = Date()
                location.requestLocation()
            }
            .onAppear {
                now = Date()
                location.requestLocation()
            }
        }
    }

    private func sendTest(_ nudge: Nudge) async {
        guard await NudgeScheduler.requestPermission() else { return }
        await NudgeScheduler.sendTest(nudge)
        sentTestFor = nudge.place.id
    }
}

struct NudgeRow: View {
    let nudge: Nudge
    let isSaved: Bool
    let onToggleSaved: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CategoryIcon(category: nudge.place.category, size: 36)
            VStack(alignment: .leading, spacing: 3) {
                Text(nudge.place.name).font(.headline)
                Text(nudge.message).font(.subheadline).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Label("\(nudge.minutes) min", systemImage: nudge.mode.symbol)
                    if let rating = nudge.place.ratingText { Text(rating) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button(action: onToggleSaved) {
                Image(systemName: isSaved ? "heart.fill" : "heart")
                    .foregroundStyle(isSaved ? Color.pink : Color.secondary)
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(isSaved ? "Unsave" : "Save")
        }
        .padding(.vertical, 2)
    }
}
