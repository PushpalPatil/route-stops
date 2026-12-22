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
        let route = try XCTUnwrap(planner.route)
        let before = planner.eta(along: route.length)
        let coffee = try XCTUnwrap(planner.candidates(for: .coffee).first)
        XCTAssertTrue(planner.addStop(placeID: coffee.id))
        XCTAssertFalse(planner.addStop(placeID: coffee.id), "no duplicates")
        let after = planner.eta(along: route.length)
        XCTAssertGreaterThanOrEqual(after.timeIntervalSince(before), PlaceCategory.coffee.typicalDwell)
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
