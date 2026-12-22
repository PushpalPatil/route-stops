import XCTest
@testable import RouteStops

final class ModelTests: XCTestCase {
    private let cal = WeeklyHours.calendar

    private func nyDate(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    func testHoursRanges() {
        let hours = WeeklyHours("Mon-Fri 07:00-18:00; Sat-Sun 08:00-17:00")
        XCTAssertEqual(hours.isOpen(at: nyDate(2026, 12, 21, 7, 30)), true)   // Monday
        XCTAssertEqual(hours.isOpen(at: nyDate(2026, 12, 26, 7, 30)), false)  // Saturday
        XCTAssertNil(WeeklyHours("").isOpen(at: Date()))
        XCTAssertEqual(WeeklyHours("Open 24 hours").isOpen(at: Date()), true)
    }

    func testHoursPastMidnightAndWeekWrap() {
        let late = WeeklyHours("Mon-Sun 06:00-01:00")
        XCTAssertEqual(late.isOpen(at: nyDate(2026, 12, 22, 0, 30)), true)  // Tue 00:30, Monday's late hours
        XCTAssertEqual(late.isOpen(at: nyDate(2026, 12, 21, 0, 30)), true)  // Mon 00:30, Sunday's late hours
        XCTAssertEqual(late.isOpen(at: nyDate(2026, 12, 22, 3, 0)), false)
        XCTAssertEqual(WeeklyHours("Sun-Sun 11:00-19:00").isOpen(at: nyDate(2026, 12, 22, 12)), false)
    }

    func testCSVQuotedFields() {
        let rows = PlaceCSV.parseRows("a,b\n\"x, y\",\"say \"\"hi\"\"\"\n")
        XCTAssertEqual(rows, [["a", "b"], ["x, y", "say \"hi\""]])
    }

    func testBundledDataFindsEveryCategoryAlongTheDemoRoute() {
        let planner = TripPlanner()
        planner.loadBundledData()
        planner.loadDemoRoute()
        XCTAssertNil(planner.loadError)
        XCTAssertGreaterThan(planner.places.count, 300)
        XCTAssertGreaterThan(planner.savedPlaceIDs.count, 300)
        XCTAssertEqual(planner.route?.name, "Flatiron to the Battery")
        for category in PlaceCategory.allCases {
            XCTAssertFalse(planner.candidates(for: category).isEmpty, "\(category)")
        }
    }

    func testStopsPushBackLaterETAs() throws {
        let planner = TripPlanner()
        planner.loadBundledData()
        planner.loadDemoRoute()
        let route = try XCTUnwrap(planner.route)
        let before = planner.eta(along: route.length)
        let coffee = try XCTUnwrap(planner.candidates(for: .coffee).first)
        XCTAssertTrue(planner.addStop(placeID: coffee.id))
        XCTAssertFalse(planner.addStop(placeID: coffee.id), "no duplicates")
        let after = planner.eta(along: route.length)
        XCTAssertGreaterThanOrEqual(after.timeIntervalSince(before), PlaceCategory.coffee.typicalDwell)
    }

    func testLiveRouteHidesPlacesBehindYou() throws {
        let planner = TripPlanner()
        planner.loadBundledData()
        planner.loadDemoRoute()
        let demo = try XCTUnwrap(planner.route)
        planner.setLiveRoute(demo)
        XCTAssertTrue(planner.isLive)
        let allFood = planner.candidates(for: .food).count
        // Jump to the middle of the route: places in the first half drop out, ETAs count from now.
        let middle = demo.points[demo.points.count / 2]
        planner.updateLivePosition(middle)
        XCTAssertGreaterThan(planner.progressAlong, 0)
        let ahead = planner.candidates(for: .food)
        XCTAssertLessThan(ahead.count, allFood)
        XCTAssertTrue(ahead.allSatisfy { $0.along >= planner.progressAlong - 50 })
        XCTAssertTrue(ahead.allSatisfy { $0.eta >= planner.startTime })
    }

    func testMinutesFilterAroundYouAndAlongRoute() {
        let planner = TripPlanner()
        planner.loadBundledData()
        XCTAssertNil(planner.route, "starts around you, with no route")
        planner.maxMinutes = 2
        let near = planner.candidates(for: .coffee)
        planner.maxMinutes = 10
        let far = planner.candidates(for: .coffee)
        XCTAssertLessThanOrEqual(near.count, far.count)
        XCTAssertTrue(far.allSatisfy { $0.minutes <= 10 && !$0.isAlongRoute })
        XCTAssertEqual(far.map(\.along), far.map(\.along).sorted(), "closest first")

        planner.loadDemoRoute()
        planner.maxMinutes = 1
        let tight = planner.candidates(for: .food)
        planner.maxMinutes = 5
        let loose = planner.candidates(for: .food)
        XCTAssertLessThanOrEqual(tight.count, loose.count)
        XCTAssertTrue(loose.allSatisfy { $0.isAlongRoute && $0.minutes <= 5 })
    }

    func testPinLayoutGroupsOverlappingDots() {
        let planner = TripPlanner()
        planner.loadBundledData()
        planner.maxMinutes = 10
        let food = planner.candidates(for: .food)
        let top = PinLayout.topPicks(food, saved: planner.savedPlaceIDs, count: 5)
        XCTAssertEqual(top.count, min(5, food.count))
        let wide = PinLayout.layout(food, topIDs: top, keep: [], cellLat: 0.006, cellLng: 0.008)
        XCTAssertEqual(wide.pins.count + wide.dots.count + wide.clusters.map(\.count).reduce(0, +), food.count)
        XCTAssertFalse(wide.clusters.isEmpty)
        let off = PinLayout.layout(food, topIDs: top, keep: [], cellLat: 0, cellLng: 0)
        XCTAssertTrue(off.clusters.isEmpty, "no clustering before the map reports its region")
    }

    func testNeighborhoodFromZIP() {
        let hours = WeeklyHours("")
        func place(_ address: String) -> Place {
            Place(id: address, name: "x", address: address, category: .coffee, why: "", hours: hours,
                  location: GeoPoint(lat: 0, lng: 0), rating: nil, reviewCount: nil)
        }
        XCTAssertEqual(place("999 Broadway, New York, NY 10010, USA").neighborhood, "Flatiron")
        XCTAssertEqual(place("1 Main St, Brooklyn, NY 11299").neighborhood, "Brooklyn")
        XCTAssertNil(place("174 5th Ave").neighborhood)
    }

    func testRideVisitsStopsInOrderAndFinishes() throws {
        let planner = TripPlanner()
        planner.loadBundledData()
        planner.loadDemoRoute()
        let coffee = try XCTUnwrap(planner.candidates(for: .coffee).first)
        let food = try XCTUnwrap(planner.candidates(for: .food).last)
        planner.addStop(placeID: coffee.id)
        planner.addStop(placeID: food.id)

        var now = Date()
        planner.startRide(now: now)
        XCTAssertEqual(planner.rideTarget?.stop?.id, planner.stops.first?.id)
        // Demo playback holds short of the stop until "I'm here".
        for _ in 0..<600 { now += 0.1; planner.simulateRide(seconds: 0.1, now: now) }
        XCTAssertEqual(planner.ridePhase, .riding)
        planner.arriveAtTarget(now: now)
        XCTAssertEqual(planner.ridePhase, .atStop)
        XCTAssertEqual(planner.leaveBy, now.addingTimeInterval(planner.stops[0].dwell))
        planner.keepRiding(now: now)
        XCTAssertEqual(planner.visitedStopIDs.count, 1)
        XCTAssertEqual(planner.stops.count, 2, "visited stops are kept")
        XCTAssertEqual(planner.rideTarget?.stop?.id, planner.stops[1].id)

        planner.arriveAtTarget(now: now)
        planner.keepRiding(now: now)
        XCTAssertTrue(planner.rideTarget?.isFinish == true)
        planner.arriveAtTarget(now: now)
        XCTAssertEqual(planner.ridePhase, .finished)
        XCTAssertEqual(planner.rideFraction, 1, accuracy: 0.001)

        planner.endRide()
        XCTAssertFalse(planner.isRiding)
        XCTAssertTrue(planner.visitedStopIDs.isEmpty)
    }

    func testRoutePointsBetweenDistances() throws {
        let planner = TripPlanner()
        planner.loadDemoRoute()
        let route = try XCTUnwrap(planner.route)
        let leg = route.points(from: 100, to: 2_000)
        XCTAssertGreaterThanOrEqual(leg.count, 2)
        XCTAssertEqual(route.point(at: route.length), route.points.last)
        XCTAssertEqual(route.point(at: 0), route.points.first)
    }

    func testQualityBarSkipsBathrooms() {
        let hours = WeeklyHours("Open 24 hours")
        let low = Place(id: "1", name: "Cafe", address: "", category: .coffee, why: "", hours: hours,
                        location: GeoPoint(lat: 40.74, lng: -73.99), rating: 4.4, reviewCount: 500)
        let loo = Place(id: "2", name: "Restroom", address: "", category: .bathroom, why: "", hours: hours,
                        location: GeoPoint(lat: 40.74, lng: -73.99), rating: nil, reviewCount: nil)
        XCTAssertFalse(low.passesQualityBar)
        XCTAssertTrue(loo.passesQualityBar)
        var saved = low
        saved.lists = ["nyc cafes"]
        XCTAssertTrue(saved.passesQualityBar, "places you saved skip the bar")
    }
}
