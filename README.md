# Detour: iOS prototype

Detour is a SwiftUI app for finding good places to stop along a bike or walking route in NYC, plus nudges for good places near you. It's the iOS version of the NYC Places of Interest project. It runs entirely on the device with bundled data: no API keys, no backend, no texting.

<p align="center">
  <img src="docs/demo.gif" width="280" alt="Picking a coffee stop on the fan, adding it, and riding to it">
</p>

| Pick a need | Pick a stop | Ride | At the stop |
|---|---|---|---|
| <img src="docs/1-fan.jpg" width="190" alt="Fan of six category buttons"> | <img src="docs/2-plan.jpg" width="190" alt="Plan sheet with three lettered options and the minutes bar"> | <img src="docs/3-ride.jpg" width="190" alt="Dark ride screen counting down 7 min to the next stop"> | <img src="docs/4-at-stop.jpg" width="190" alt="You're here, leave by 5:02"> |

## Design goals

- **30 seconds in the app, then eyes on the road.** The app opens straight on a fan of six choices sized for one thumb. One tap shows three options, one tap adds one, one tap goes.
- **Show the cost, not the data.** Each option says what it adds to the ride ("Add +12m"), and a single bar sets how far off the route you're willing to go. Once you ride, that bar becomes your progress line.
- **Glanceable while moving.** The map turns dark on Go, and the sheet shows one huge number: minutes to the next stop, then the time to leave by.
- **Built from real taste.** Places come from my own Google Maps saved lists (matched to Places API data), plus a 4.5★ / 100-review bar for everything else.

## Run it

1. Clone the repo, then double-click **RouteStops.xcodeproj** (Xcode 15 or later).
2. Pick an iPhone simulator at the top of the window and press **Run** (⌘R). Press ⌘U to run the unit tests.
3. In the simulator, choose **Features > Location > Custom Location** and enter `40.7425, -73.9895` (16 Madison Square West), or pick **City Bicycle Ride** to watch live tracking move along a route.

To run it on your own iPhone, pick your team under the RouteStops target's **Signing & Capabilities** and change the bundle ID from `com.example.routestops`.

The project file is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen). If you add files, either add them in Xcode or run `xcodegen` again.

## What it does

| Tab | Project idea | What you can try |
|---|---|---|
| **Route** | 1. Stops along a route | The "Fan into ride" design. The app opens on a fan of six category buttons around your thumb, each with a count; "All" shows everything. Picking one flies the buttons to a row at the top and slides up a sheet with the best three places, lettered to match the pins. The bar at the bottom of the sheet picks how far off your route a stop may be (1 to 20 min); tap **Add** (it shows the minutes it adds), then **Go**, and the bar becomes the ride's progress line. With no route, the bar sets how many minutes from you, and each place has **Go**, which routes there and starts the ride. A Bike / Walk switch sits at the top. Where to? searches any destination from your live location, and imports GPX or the demo route. **Riding:** the map turns dark and frames the current leg, and the sheet counts down to the next stop ("8 min left"), with "I'm here", "Leave by 9:30" / "Keep riding" at a stop, and "You made it" at the end. "+" mid-ride reopens the fan with only places still ahead. Demo and GPX routes play back sped up; live routes follow your location. |
| (trip details) | Google My Maps view | Once a route has stops, tap the list button next to **Go** to set the start time, change how long you stay at each stop, and **Export to My Maps**: a `.kml` with one layer per category plus the route, ready for Google My Maps. |
| **Nearby** | 2. Saved-place nudges | Good places that are open now and within N minutes, with saved places (♥) ranked first. Swipe a row, or use the bell, to get a test notification ("Cycle 6 min and get the chocolate chip walnut cookie at Levain."). |
| **Nudges** | 3. Timed nudges | The 8:30, 3:00 and 9:30 windows from the notes. Schedules a week of local notifications, with a different open place for each window. It's the push version of the Twilio texts. |

The "good place" rule follows the project notes: 4.5★ or higher and 100+ reviews, open when you'd arrive. Bathrooms skip the rating rule, and so do places from your own saved lists, which also show as saved (♥) and rank first in Nearby.

## Code tour

```
RouteStops.xcodeproj         Xcode project (generated from project.yml)
RouteStopsTests/             XCTest unit tests for the model layer
RouteStops/
  Info.plist                 iOS 17, location "when in use" text
  RouteStopsApp.swift        App entry, tabs, foreground notification banners
  Model/                     Plain Swift, no UI
    Place.swift              Place, categories, the quality rule
    WeeklyHours.swift        Parses "Mon-Fri 07:00-18:00; Sat-Sun 08:00-17:00", past-midnight hours, open-at checks in NY time
    PlaceCSV.swift           CSV parser for the place database (quoted fields, commas, newlines)
    Route.swift              GPX parser, haversine, projecting a place onto the route (distance off, metres along)
    TripPlanner.swift        @Observable state: candidates per category, stops, ETAs that include dwell time
    Nudges.swift             Nudge ranking and picking, KML export for Google My Maps
  Services/
    LocationProvider.swift   CoreLocation wrapper, falls back to 16 Madison Square West
    NudgeScheduler.swift     UserNotifications: test nudge, a week of window nudges
  Views/                     SwiftUI + MapKit for SwiftUI (Map, Marker, Annotation, MapPolyline)
  Resources/
    places.csv               42 places: places-v1.csv plus the places found along the demo route (Google Places data, Dec 2026)
    saved-places.csv         335 restaurants and cafes from Pushpal's Google Maps saved lists
    flatiron-to-battery.gpx  Demo route
saved-places/                Google Takeout export of the saved lists (input)
tools/import_saved_places.py Matches each saved place with the Places API and writes saved-places.csv
```

Things worth pointing to in an interview:
- **Observation framework** (`@Observable`, `@Bindable`) for app state, with the logic kept in plain Swift types so it can be unit tested without the UI.
- **MapKit for SwiftUI**: lettered pins synced with the plan sheet's options, route legs drawn in three states while riding (done, current, ahead), and a dark map style for the ride.
- **One screen that changes** instead of pushed pages: `matchedGeometryEffect` flies the fan's buttons into the chip row, with Reduce Motion respected throughout.
- **Live routing**: `MKLocalSearchCompleter` for "Where to?" and `MKDirections` cycling routes, falling back to walking.
- **Transferable** with a `FileRepresentation` that exports KML through the share sheet.
- **Privacy by design**: "when in use" location at block-level accuracy, nudges are local notifications, nothing leaves the phone.

## Status and next steps

The app builds and runs in Xcode (iOS 17+), and the demo above is a recording from the iPhone 17 Pro simulator. The `Model/` layer is plain Swift covered by XCTest unit tests (hours, CSV, routes, ETAs, the minutes filter, pin layout and the ride flow).

Good next steps:
1. More tests, for `NudgePicker` and the GPX parser, plus UI tests for the plan-to-ride flow.
2. Live data: call the Places API (New) through a small proxy so the key isn't in the app.
3. Region monitoring (`CLMonitor`) for real "you're near a saved place" nudges.
4. Rebuild the route when you switch between bike and walk on a live route (today only the times update).
5. Plain-English or voice requests ("coffee in about an hour, then lunch near the water").
