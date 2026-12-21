import SwiftUI

/// The planned trip: start time, stops with ETAs, and export to Google My Maps.
struct ItineraryView: View {
    @Environment(TripPlanner.self) private var planner
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var planner = planner

        NavigationStack {
            List {
                Section {
                    DatePicker("Leave at", selection: $planner.startTime)
                    Picker("Going by", selection: $planner.mode) {
                        ForEach(TravelMode.allCases) { mode in
                            Label(mode.title, systemImage: mode.symbol).tag(mode)
                        }
                    }
                }

                Section {
                    if planner.stops.isEmpty {
                        ContentUnavailableView(
                            "No stops yet",
                            systemImage: "mappin.and.ellipse",
                            description: Text("Pick a category on the map, then drag a place onto the trip bar or tap +.")
                        )
                    }
                    ForEach(Array(planner.stops.enumerated()), id: \.element.id) { index, stop in
                        StopRow(number: index + 1, stop: stop, eta: planner.eta(for: stop)) { minutes in
                            planner.setDwell(TimeInterval(minutes * 60), for: stop.id)
                        }
                    }
                    .onDelete { planner.removeStops(at: $0) }
                } header: {
                    Text("Stops")
                } footer: {
                    if let route = planner.route, let finish = planner.finishTime {
                        Text(String(format: "%.1f km route. Arrive at the finish around %@.",
                                    route.length / 1000, finish.shortTime))
                    }
                }
            }
            .navigationTitle(planner.route?.name ?? "Trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if let route = planner.route, !planner.stops.isEmpty {
                        ShareLink(
                            item: KMLFile(
                                name: "\(route.name) stops",
                                kml: KMLExporter.kml(route: route, stops: planner.stops, etaFor: planner.eta(for:))
                            ),
                            preview: SharePreview("\(route.name) stops for Google My Maps", image: Image(systemName: "map"))
                        ) {
                            Label("Export to My Maps", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
        }
    }
}

private struct StopRow: View {
    let number: Int
    let stop: Stop
    let eta: Date
    let onDwellChange: (Int) -> Void

    var body: some View {
        let place = stop.place
        let minutes = Int(stop.dwell / 60)

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                StopBadge(number: number, category: place.category)
                VStack(alignment: .leading, spacing: 2) {
                    Text(place.name).font(.headline)
                    if !place.why.isEmpty {
                        Text("Get \(place.why)").font(.subheadline).italic().foregroundStyle(.secondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(eta.shortTime).font(.subheadline.monospacedDigit().weight(.semibold))
                    OpenBadge(isOpen: place.hours.isOpen(at: eta), time: eta)
                }
            }
            HStack {
                Stepper("Stay \(minutes) min", value: Binding(
                    get: { minutes },
                    set: { onDwellChange($0) }
                ), in: 5...120, step: 5)
                .font(.subheadline)
                if let url = place.googleMapsURL {
                    Link(destination: url) {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .accessibilityLabel("Open in Google Maps")
                }
            }
        }
        .padding(.vertical, 4)
    }
}
