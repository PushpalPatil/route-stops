#!/usr/bin/env python3
"""Turn Google Takeout saved lists (saved-places/*.csv) into the app's place CSV.

Takeout lists only have a title, a note and a Maps URL. This looks each place up with the
Places API (New), matches it exactly by the CID in the URL, keeps NYC restaurants and cafes, and
fetches rating, review count and opening hours.

Usage:
  export GOOGLE_MAPS_API_KEY=...
  python3 tools/import_saved_places.py saved-places RouteStops/Resources/saved-places.csv

Cost: one Text Search (Pro fields) per saved place, plus one Place Details (Enterprise fields)
per kept place. Both stay inside Google's free monthly usage for a few hundred places.
Standard library only.
"""
import argparse, concurrent.futures as cf, csv, glob, json, os, re, urllib.request

SKIP_LISTS = ("SF ", "Saved for later")  # not NYC, or not places
NYC_BOX = (40.45, 40.95, -74.30, -73.65)  # lat min/max, lng min/max
SEARCH_MASK = ",".join("places." + f for f in
                       ["id", "displayName", "formattedAddress", "location", "primaryType", "types", "googleMapsUri"])
DETAIL_MASK = "rating,userRatingCount,regularOpeningHours,businessStatus"
DAYS = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]


def call(url, body, mask, key):
    req = urllib.request.Request(url, json.dumps(body).encode() if body else None,
                                 {"Content-Type": "application/json", "X-Goog-Api-Key": key,
                                  "X-Goog-FieldMask": mask}, method="POST" if body else "GET")
    return json.load(urllib.request.urlopen(req, timeout=30))


def read_lists(folder):
    places = {}
    for path in sorted(glob.glob(os.path.join(folder, "*.csv"))):
        name = os.path.basename(path)[:-4]
        if name.startswith(SKIP_LISTS):
            continue
        for row in csv.DictReader(open(path, encoding="utf-8")):
            url = row.get("URL") or ""
            m = re.search(r":0x([0-9a-f]+)$", url)
            if "google.com/maps/place" not in url or not m:
                continue
            e = places.setdefault(url, {"title": row["Title"], "note": row.get("Note") or "", "lists": [],
                                        "cid": str(int(m.group(1), 16)), "place": None})
            e["lists"].append(name)
            if row.get("Note") and not e["note"]:
                e["note"] = row["Note"]
    return list(places.values())


def resolve(e, key):
    """Find the place whose Maps URL has the same CID. Try near NYC first, then with 'New York' added."""
    queries = [({"textQuery": e["title"], "pageSize": 5,
                 "locationBias": {"circle": {"center": {"latitude": 40.73, "longitude": -73.97}, "radius": 40000}}}),
               ({"textQuery": e["title"] + " New York", "pageSize": 10})]
    for body in queries:
        try:
            found = call("https://places.googleapis.com/v1/places:searchText", body, SEARCH_MASK, key)
        except Exception:
            continue
        for p in found.get("places", []):
            if "cid=" + e["cid"] in p.get("googleMapsUri", ""):
                e["place"] = p
                return e
    return e


CAFE_TYPES = {"cafe", "coffee_shop", "tea_house"}


def app_category(p):
    """The app category for an NYC restaurant or cafe, else None."""
    lat, lng = p["location"]["latitude"], p["location"]["longitude"]
    if not (NYC_BOX[0] < lat < NYC_BOX[1] and NYC_BOX[2] < lng < NYC_BOX[3]):
        return None
    t = p.get("primaryType") or ""
    if t in CAFE_TYPES:
        return "coffee"
    if t == "restaurant" or t.endswith("_restaurant"):
        return "food"
    return None


def hours_text(h):
    """Places regularOpeningHours -> "Mon-Fri 12:00-22:00; Sat-Sun 11:00-23:00" (repeat days for split shifts)."""
    if not h or "periods" not in h:
        return ""
    per_day = {i: [] for i in range(7)}
    for p in h["periods"]:
        o, c = p.get("open"), p.get("close")
        if c is None:
            return "Open 24 hours"
        day = (o["day"] + 6) % 7  # Places: 0 = Sunday
        per_day[day].append(f'{o["hour"]:02d}:{o.get("minute", 0):02d}-{c["hour"]:02d}:{c.get("minute", 0):02d}')
    # Group consecutive days with the same shifts.
    chunks, start = [], 0
    for d in range(1, 8):
        if d == 7 or per_day[d] != per_day[start]:
            for shift in per_day[start]:
                days = DAYS[start] if d - 1 == start else f"{DAYS[start]}-{DAYS[d - 1]}"
                chunks.append(f"{days} {shift}")
            start = d
    return "; ".join(chunks)


def write_csv(rows, out):
    cols = ["name", "location", "category", "why", "hours", "lat", "lng", "rating", "review_count",
            "google_place_id", "lists"]
    with open(out, "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=cols)
        w.writeheader()
        for e in sorted(rows, key=lambda e: e["place"]["displayName"]["text"].lower()):
            p, d = e["place"], e.get("details") or {}
            w.writerow({"name": p["displayName"]["text"], "location": p.get("formattedAddress", "").replace(", USA", ""),
                        "category": app_category(p), "why": e["note"], "hours": hours_text(d.get("regularOpeningHours")),
                        "lat": p["location"]["latitude"], "lng": p["location"]["longitude"],
                        "rating": d.get("rating", ""), "review_count": d.get("userRatingCount", ""),
                        "google_place_id": p["id"], "lists": "|".join(e["lists"])})


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("folder")
    ap.add_argument("out")
    ap.add_argument("--from-json", help="skip the API and reuse a saved lookup")
    a = ap.parse_args()
    if a.from_json:
        rows = json.load(open(a.from_json))
    else:
        key = os.environ["GOOGLE_MAPS_API_KEY"]
        with cf.ThreadPoolExecutor(8) as ex:
            saved = list(ex.map(lambda e: resolve(e, key), read_lists(a.folder)))
        rows = [e for e in saved if e["place"] and app_category(e["place"])]

        def details(e):
            try:
                e["details"] = call("https://places.googleapis.com/v1/places/" + e["place"]["id"], None, DETAIL_MASK, key)
            except Exception:
                e["details"] = {}
            return e
        with cf.ThreadPoolExecutor(8) as ex:
            rows = list(ex.map(details, rows))
        print(f"{len(saved)} saved places, {sum(1 for e in saved if e['place'])} matched, {len(rows)} NYC restaurants and cafes")
        missed = [e["title"] for e in saved if not e["place"]]
        if missed:
            print("Not matched:", ", ".join(missed))
    rows = [e for e in rows if (e.get("details") or {}).get("businessStatus", "OPERATIONAL") == "OPERATIONAL"]
    write_csv(rows, a.out)
    print(f"Wrote {len(rows)} places to {a.out}")


if __name__ == "__main__":
    main()
