# Count Smart Collections Lightroom Classic Plugin
Simple Plugin used to count Smart Collections (film rolls) nested under a top-level collection set, broken down by process type and camera.

In my exact use case, the top level collection set is **Film Scans**. The plugin recursively walks every collection set under it, at any depth, and counts every Smart Collection it finds — regardless of how the sub-folders are organized (e.g. "Imported" vs "Processed"). Empty sets are skipped.

The top-level collection name can be changed via the constant defined in the script:

```lua
TOP_LEVEL_COLLECTION_NAME = "Film Scans"
```

## B&W vs C41

Each Smart Collection is classified as B&W if its name contains a known black & white film stock (see below) or the string "bw" (case-insensitive), and as C41 otherwise:

```lua
BLACK_AND_WHITE_STRING_MATCH = "bw"
```

## Film stocks

The film stock is read from each Smart Collection's name (`2026.12.05: Leica M7: Kodak Portra 400`) and tallied per film format. Shorthand is normalized, so "Portra 400" and "Kodak Portra 400" are the same stock, and "Kodak Gold" counts as Kodak Gold 200. Kodacolor 100 is the renamed ProImage 100, so both count as "Kodacolor/ProImage 100". Rolls whose name has no known stock are listed in the results; add new stocks to `SmartCollectionCounter.lrplugin/FilmStock.lua`.

## Roll codes

`rolls` in the JSON lists each roll with the keyword its Smart Collection is built on (`Keywords contains dev-06.06`), lowercased without hyphens, underscores or spaces, which is how SmugMug stores keywords. autoblogger counts the same codes on the photos in each gallery, so the stats page can show which galleries used a film stock. autoblogger only looks at keywords that start with `dev`.

## Rolls developed by AGO

A Smart Collection counts as developed by AGO if at least one of its photos has the keyword `ago` (case-insensitive, whole keyword only). The tally is shown per film format and in the grand total. The keyword can be changed via the constant defined in the script:

```lua
AGO_KEYWORD = "ago"
```

## Camera breakdown

If the [Negative Lab Pro](https://negativelabpro.com/) plugin (`com.nate.photographic.negative`) has written camera make/model metadata to a photo, the counter reads it from the first few photos in each Smart Collection and tallies totals per camera. Smart Collections with no NLP camera metadata are bucketed as "Unknown", and the output lists exactly which Smart Collections are missing it so you know where to add it.

The camera breakdown is grouped by film format — **35mm**, **Medium Format**, then **Large Format** — determined by matching those strings against any segment of each Smart Collection's folder path (so a sort-order prefix like "•35mm" still matches). Within each format group, cameras are listed alphabetically. If the folder path doesn't match a known format, the camera decides it (`CAMERA_FORMATS` in the script). Cameras that aren't in that table either are listed last, without a header.

## Film roll stats for the Yearly Image Stats posts

Each run also saves its counts as JSON to `~/Library/Application Support/Adobe/Lightroom/film_roll_stats.json` (Lightroom's app data folder); the results dialog shows the path. The counter itself talks to nothing else.

To get the counts onto the blog, run **File -> Plug-in Extras -> AutoBlogger: Send Film Roll Stats** from the [AutoBloggerSync](https://github.com/mjelks/web-stack/tree/main/apps/autoblogger/tools/lightroom-plugin) plugin. It pipes the file over its usual SSH connection into autoblogger's `bin/import_film_roll_stats.rb`. That saves the JSON to the Ghost **draft** post *Film Roll Stats*, which stays a draft, and prints its preview link. contact-form-server serves the JSON at `/api/film-roll-stats` for the *Yearly Image Stats* pages, which read `by_year[<year>]`.

```jsonc
{
  "generated_at": "2026-12-22T18:00:00Z",
  "collection_set": "Film Scans",
  "totals":  { "total": 169, "bw": 40, "c41": 129, "ago": 6 },
  "formats": [ { "name": "35mm", "total": 120, "bw": 30, "c41": 90, "ago": 4 } ],
  "cameras": [ { "camera": "Leica M7", "format": "35mm", "total": 50, "bw": 10, "c41": 40 } ],
  "film_stocks": [ { "name": "Kodak Gold 200", "total": 94, "bw": false, "formats": { "35mm": 34, "Medium Format": 60 } } ],
  "rolls": [ { "code": "dev06.06", "stock": "Kodak Portra 400", "format": "35mm", "camera": "Leica M7", "year": "2026" } ],
  "by_year": {
    "2026": { "total": 60, "bw": 12, "c41": 48, "ago": 6,
              "formats": { "35mm": { "total": 40, "bw": 8, "c41": 32, "ago": 4 } },
              "cameras": { "Leica M7": { "total": 20, "bw": 4, "c41": 16 } },
              "film_stocks": { "Kodak Gold 200": { "total": 20, "bw": false, "formats": { "35mm": 20 } } } }
  },
  "undated_rolls": [],          // rolls whose name doesn't start with YYYY.MM.DD
  "unknown_camera_rolls": [],   // rolls missing NLP camera metadata
  "unknown_stock_rolls": []     // rolls whose name has no known film stock
}
```

`by_year` uses the date that starts each Smart Collection's name (e.g. `2026.12.05: Leica M7: Kodak Portra 400`); rolls without one are listed in `undated_rolls` and only counted in the overall totals.

## Installation

Add the plugin via the Lightroom `File -> Plug-in Manager...` dialog. Once installed, run it from `File -> Plug-in Extras -> Count Smart Collections in Film Scans`.

<img width="531" height="722" alt="Screenshot 2026-08-17 at 11 38 35 AM" src="https://github.com/user-attachments/assets/4daecf5c-a886-4593-83d6-1e1875999052" />


## Logging

Each run is logged to `CountSmartCollections.log`, including every Smart Collection counted as developed by AGO. On macOS, follow it while the counter runs with:

```sh
tail -f ~/Library/Logs/Adobe/Lightroom/LrClassicLogs/CountSmartCollections.log
```

Example output:

```
2026-12-11 17:54:27.2640000-08:00, INFO  Count started
2026-12-11 17:54:28.6500000-08:00, INFO  AGO roll: •35mm > Imported > 2026.12.05: Leica M7: Kodak Portra 400
2026-12-11 17:55:11.1410000-08:00, INFO  AGO roll: •35mm > Processed > 2026.11.30: Leica M7: Roll 1: Kodak Gold 200
2026-12-11 17:55:11.3000000-08:00, INFO  AGO roll: •35mm > Processed > 2026.11.30: Leica M7: Roll 2: Kodak Gold 200
2026-12-11 17:55:11.4580000-08:00, INFO  AGO roll: •35mm > Processed > 2026.12.04: Canon Rebel G: Kodak Gold 200
2026-12-11 17:55:11.6290000-08:00, INFO  AGO roll: •Medium Format > Imported > 2026.12.05: Plaubel Makina 67: Kodak Gold 200 Copy
2026-12-11 17:57:06.8720000-08:00, INFO  AGO roll: •Medium Format > Processed > 2026.12.05: Plaubel Makina 67: Kodak Gold 200
2026-12-11 17:57:06.8790000-08:00, INFO  Count finished: 169 rolls, 6 developed by AGO
```

The current version also logs a `Found AGO keyword photos` line after `Count started`.

New runs are added to the end of the file. If something goes wrong during a run, Lightroom also shows an error popup.
