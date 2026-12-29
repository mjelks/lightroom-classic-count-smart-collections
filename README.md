# Count Smart Collections Lightroom Classic Plugin
Simple Plugin used to count Smart Collections (film rolls) nested under a top-level collection set. It adds two items to **File -> Plug-in Extras**:

- **Count Smart Collections in Film Scans**: rolls by film format (B&W / C41), the grand total, and rolls by camera.
- **Film Development Summary**: film stocks, rolls developed by AGO, and C41 chemistry use by kit. It also saves every count as JSON for the *Yearly Image Stats* posts (see below).

In my exact use case, the top level collection set is **Film Scans**. The plugin recursively walks every collection set under it, at any depth, and counts every Smart Collection it finds — regardless of how the sub-folders are organized (e.g. "Imported" vs "Processed"). Empty sets are skipped.

The top-level collection name can be changed via the constant in `RollScan.lua`, which both menu items use to read the rolls:

```lua
RollScan.TOP_LEVEL_COLLECTION_NAME = "Film Scans"
```

## B&W vs C41

Each Smart Collection is classified as B&W if its name contains a known black & white film stock (see below) or the string "bw" (case-insensitive), and as C41 otherwise:

```lua
RollScan.BLACK_AND_WHITE_STRING_MATCH = "bw"
```

## Film stocks

The film stock is read from each Smart Collection's name (`2026.12.05: Leica M7: Kodak Portra 400`) and tallied per film format. Shorthand is normalized, so "Portra 400" and "Kodak Portra 400" are the same stock, and "Kodak Gold" counts as Kodak Gold 200. Kodacolor 100 is the renamed ProImage 100, so both count as "Kodacolor/ProImage 100". Rolls whose name has no known stock are listed in the results; add new stocks to `SmartCollectionCounter.lrplugin/FilmStock.lua`.

## Roll codes

`rolls` in the JSON lists each roll with the keyword its Smart Collection is built on (`Keywords contains dev-06.06`), lowercased without hyphens, underscores or spaces, which is how SmugMug stores keywords. autoblogger counts the same codes on the photos in each gallery, so the stats page can show which galleries used a film stock. autoblogger only looks at keywords that start with `dev`.

## Rolls developed by AGO

A Smart Collection counts as developed by AGO if at least one of its photos has the keyword `ago` (case-insensitive, whole keyword only). Film Development Summary shows the tally per film format and in total. The keyword can be changed via the constant in `RollScan.lua`:

```lua
RollScan.AGO_KEYWORD = "ago"
```

## C41 chemistry by kit

Film Development Summary also shows how many rolls went through each batch of C41 chemistry, read from the keyword each roll's Smart Collection is built on. `dev-02.16` is the 16th roll through series 02. A new series starts with fresh chemistry: either a whole 2.5L kit, or a developer refresh packet (developer mixed up, bleach and fixer topped up). A finished series whose last C41 roll is number 18 or lower (`Chemistry.PACKET_MAX_ROLLS`) is a refresh packet, a longer one a kit. The series in use is a kit once it passes 18 rolls; until then it's taken to be the opposite of the one before it, since kits and packets alternate.

```
C41 Chemistry by Kit:
Series · kit · roll numbers · dates: C41 rolls
dev-09 · 2.5L kit · rolls 19–42 · 2026-01-09 – 2026-02-01: 24
dev-01 · Refresh packet · rolls 1–17 · 2026-02-08 – 2026-03-08: 17
dev-02 · 2.5L kit · rolls 1–46 · 2026-03-16 – 2026-06-30: 46
...
dev-06 · 2.5L kit, in use · rolls 1–9 · 2026-12-18 – 2026-12-28: 9
Total: 164 C41
Rolls developed: 164 C41 + 15 B&W = 179
```

B&W rolls use their own chemistry, so they aren't counted against any kit. A B&W roll numbered like a kit's (`dev-02.40-bw`) only marks the session it was developed in. The JSON still has each kit's `bw` count and `bw_separate` (B&W rolls with other keywords). C41 rolls with no `dev-<series>.<roll>` keyword are listed. Series numbers restart each year, so they're assumed unique within one catalog; a series that started the year before (dev-09 above) starts at a higher roll number.

## Camera breakdown

If the [Negative Lab Pro](https://negativelabpro.com/) plugin (`com.nate.photographic.negative`) has written camera make/model metadata to a photo, the counter reads it from the first few photos in each Smart Collection and tallies totals per camera. Smart Collections with no NLP camera metadata are bucketed as "Unknown", and the output lists exactly which Smart Collections are missing it so you know where to add it.

The camera breakdown is grouped by film format — **35mm**, **Medium Format**, then **Large Format** — determined by matching those strings against any segment of each Smart Collection's folder path (so a sort-order prefix like "•35mm" still matches). Within each format group, cameras are listed alphabetically. If the folder path doesn't match a known format, the camera decides it (`CAMERA_FORMATS` in `RollScan.lua`). Cameras that aren't in that table either are listed last, without a header.

## Film roll stats for the Yearly Image Stats posts

Each run of **Film Development Summary** saves every count as JSON to `~/Library/Application Support/Adobe/Lightroom/film_roll_stats.json` (Lightroom's app data folder) and logs the path (see Logging). Count Smart Collections in Film Scans doesn't save anything. Neither talks to anything else.

To get the counts onto the blog, run **File -> Plug-in Extras -> AutoBlogger: Send Film Roll Stats** from the [AutoBloggerSync](https://github.com/mjelks/web-stack/tree/main/apps/autoblogger/tools/lightroom-plugin) plugin. It pipes the file over its usual SSH connection into autoblogger's `bin/import_film_roll_stats.rb`. That saves the JSON to the Ghost **draft** post *Film Roll Stats*, which stays a draft, and prints its preview link. contact-form-server serves the JSON at `/api/film-roll-stats` for the *Yearly Image Stats* pages, which read `by_year[<year>]`.

```jsonc
{
  "generated_at": "2026-12-22T18:00:00Z",
  "collection_set": "Film Scans",
  "totals":  { "total": 169, "bw": 40, "c41": 129, "ago": 6 },
  "formats": [ { "name": "35mm", "total": 120, "bw": 30, "c41": 90, "ago": 4 } ],
  "cameras": [ { "camera": "Leica M7", "format": "35mm", "total": 50, "bw": 10, "c41": 40 } ],
  "film_stocks": [ { "name": "Kodak Gold 200", "total": 94, "bw": false, "formats": { "35mm": 34, "Medium Format": 60 } } ],
  "chemistry": {
    "kits": [ { "series": "06", "label": "dev-06", "type": "kit", "type_name": "2.5L kit", "in_use": true,
                "total": 10, "c41": 9, "bw": 1, "ago": 9, "first_number": 1, "last_number": 9,
                "first_date": "2026-12-18", "last_date": "2026-12-28" } ],
    "bw_separate": 9            // B&W rolls on separate chemistry
  },
  "rolls": [ { "code": "dev06.06", "stock": "Kodak Portra 400", "format": "35mm", "camera": "Leica M7", "year": "2026" } ],
  "by_year": {
    "2026": { "total": 60, "bw": 12, "c41": 48, "ago": 6,
              "formats": { "35mm": { "total": 40, "bw": 8, "c41": 32, "ago": 4 } },
              "cameras": { "Leica M7": { "total": 20, "bw": 4, "c41": 16 } },
              "film_stocks": { "Kodak Gold 200": { "total": 20, "bw": false, "formats": { "35mm": 20 } } },
              "chemistry": { "kits": [ ... ], "bw_separate": 9 } }   // that year's rolls; type and in_use from the whole series
  },
  "undated_rolls": [],          // rolls whose name doesn't start with YYYY.MM.DD
  "unknown_camera_rolls": [],   // rolls missing NLP camera metadata
  "unknown_stock_rolls": []     // rolls whose name has no known film stock
}
```

`by_year` uses the date that starts each Smart Collection's name (e.g. `2026.12.05: Leica M7: Kodak Portra 400`); rolls without one are listed in `undated_rolls` and only counted in the overall totals.

## Installation

Add the plugin via the Lightroom `File -> Plug-in Manager...` dialog. Once installed, run it from `File -> Plug-in Extras -> Count Smart Collections in Film Scans` or `File -> Plug-in Extras -> Film Development Summary`.

<img width="531" height="722" alt="Screenshot 2026-08-17 at 11 38 35 AM" src="https://github.com/user-attachments/assets/4daecf5c-a886-4593-83d6-1e1875999052" />


## Logging

Both menu items log to `CountSmartCollections.log`. Film Development Summary logs every Smart Collection counted as developed by AGO and where it saved the stats for AutoBlogger. On macOS, follow it with:

```sh
tail -f ~/Library/Logs/Adobe/Lightroom/LrClassicLogs/CountSmartCollections.log
```

Example output from Film Development Summary:

```
2026-12-29 12:10:02.1150000-08:00, INFO  Film development summary started
2026-12-29 12:11:40.3310000-08:00, INFO  Film development summary: 179 rolls, 15 developed by AGO, 7 chemistry series
2026-12-29 12:11:40.3320000-08:00, INFO  AGO roll: •35mm > Processed > 2026.11.30: Leica M7: Roll 1: Kodak Gold 200
...
2026-12-29 12:11:40.4100000-08:00, INFO  Saved film roll stats for AutoBlogger (send with AutoBlogger: Send Film Roll Stats): /Users/<you>/Library/Application Support/Adobe/Lightroom/film_roll_stats.json
```

## Tests

The plain-Lua modules (`Chemistry.lua`, `RollTally.lua`, `FilmStock.lua`, `JsonEncode.lua`) have tests that run without Lightroom:

```sh
lua tests/run.lua
```
