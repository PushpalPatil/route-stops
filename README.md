# Route Stops: iOS prototype

A SwiftUI app for finding good places to stop along a bike or walking route in NYC, plus nudges for good places near you. It's the iOS version of the NYC Places of Interest project. It runs entirely on the device with bundled data: no API keys, no backend, no texting.

## Run it

1. Unzip, then double-click **RouteStops.xcodeproj** (Xcode 15 or later).
2. Pick an iPhone simulator at the top of the window and press **Run** (⌘R). Press ⌘U to run the unit tests.
3. In the simulator, choose **Features > Location > Custom Location** and enter `40.7425, -73.9895` (16 Madison Square West), or pick **City Bicycle Ride** to watch live tracking move along a route.

To run it on your own iPhone, pick your team under the RouteStops target's **Signing & Capabilities** and change the bundle ID from `com.example.routestops`.

The project file is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen). If you add files, either add them in Xcode or run `xcodegen` again.

## What it does

| Tab | Project idea | What you can try |
|---|---|---|
| **Route** | 1. Stops along a route | Laid out like Apple Maps: a full-screen map with a floating search bar and category chips, and a drawer you drag between a peek, a card carousel and a full list. Top picks get full pins, the rest are dots that group into numbered bubbles until you zoom in, and swiping the cards moves the map (tapping a pin brings up its card). Tap **Where to?** and search for a place or address: the app plans a route from your live location (Apple Maps cycling directions for bike trips, walking otherwise) and keeps up as you move, hiding places you've passed and counting ETAs from now. In the simulator, set a location under Features > Location first. Or pick the demo route, which runs from the Flatiron to the Battery. With no destination, the map shows places around you. Tap a category (Coffee, Food, Dessert, Views, Sights, Bathroom), then use the **≤ X min** menu to choose how far you'll go: up to X minutes from you (shown as a circle), or up to X minutes off the route once you have one. With a route, places appear in the order you'll pass them. Each card shows the "why", the rating, how far off the route it is, and whether it's open when you'll get there. **Long-press a card and drag it onto the trip bar** (or tap +) to add a stop. Later ETAs shift to account for time spent at earlier stops. Import your own Strava or AllTrails GPX with the ⬇ button. |
| (trip sheet) | Google My Maps view | Tap the trip bar to set the start time, change how long you stay at each stop, and **Export to My Maps**: a `.kml` with one layer per category plus the route, ready for Google My Maps. |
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
- **MapKit for SwiftUI** with map selection synced to a horizontal card carousel.
- **Transferable** drag and drop (cards onto the trip bar) and a `FileRepresentation` that exports KML through the share sheet.
- **Privacy by design**: "when in use" location at block-level accuracy, nudges are local notifications, nothing leaves the phone.

## Status and next steps

The code was written without a Mac. The `Model/` layer has been compiled with Swift 6.0.3 (Swift 5 language mode) and checked against the bundled data: all six categories find places along the demo route, and hours that run past midnight work. The SwiftUI, MapKit and notification code **hasn't been compiled yet**, so expect a few small fixes on the first build in Xcode. The unit tests type-check too.

Good next steps:
1. More tests, for `NudgePicker` and the GPX parser.
2. Screenshots or a 30-second screen recording for the portfolio.
3. Live data: call the Places API (New) through a small proxy so the key isn't in the app.
4. Region monitoring (`CLMonitor`) for real "you're near a saved place" nudges.
5. Plain-English or voice requests ("coffee in about an hour, then lunch near the water").
