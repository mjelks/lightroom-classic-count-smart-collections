# Count Smart Collections Lightroom Classic Plugin
Simple Plugin used to count Smart Collections (film rolls) nested under a top-level collection set, broken down by process type and camera.

In my exact use case, the top level collection set is **Film Scans**. The plugin recursively walks every collection set under it, at any depth, and counts every Smart Collection it finds — regardless of how the sub-folders are organized (e.g. "Imported" vs "Processed"). Empty sets are skipped.

The top-level collection name can be changed via the constant defined in the script:

```lua
TOP_LEVEL_COLLECTION_NAME = "Film Scans"
```

## B&W vs C41

Each Smart Collection is classified as B&W or C41 based on whether its name contains the string "bw" (case-insensitive):

```lua
BLACK_AND_WHITE_STRING_MATCH = "bw"
```

## Rolls developed by AGO

A Smart Collection counts as developed by AGO if at least one of its photos has the keyword `ago` (case-insensitive, whole keyword only). The tally is shown per film format and in the grand total. The keyword can be changed via the constant defined in the script:

```lua
AGO_KEYWORD = "ago"
```

## Camera breakdown

If the [Negative Lab Pro](https://negativelabpro.com/) plugin (`com.nate.photographic.negative`) has written camera make/model metadata to a photo, the counter reads it from the first few photos in each Smart Collection and tallies totals per camera. Smart Collections with no NLP camera metadata are bucketed as "Unknown", and the output lists exactly which Smart Collections are missing it so you know where to add it.

The camera breakdown is grouped by film format — **35mm**, **Medium Format**, then **Large Format** — determined by matching those strings against any segment of each Smart Collection's folder path (so a sort-order prefix like "•35mm" still matches). Within each format group, cameras are listed alphabetically. Cameras whose folder path doesn't match a known format are listed last, without a header.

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
