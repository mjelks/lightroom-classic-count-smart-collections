local LrApplication = import 'LrApplication'
local LrDialogs = import 'LrDialogs'
local LrTasks = import 'LrTasks'
local LrFunctionContext = import 'LrFunctionContext'
local LrProgressScope = import 'LrProgressScope'
local LrLogger = import 'LrLogger'
local LrPathUtils = import 'LrPathUtils'

local JsonEncode = require 'JsonEncode'
local FilmStock = require 'FilmStock'

local logger = LrLogger('CountSmartCollections')
logger:enable('logfile')

TOP_LEVEL_COLLECTION_NAME = "Film Scans"
BLACK_AND_WHITE_STRING_MATCH = "bw" -- case-insensitive
AGO_KEYWORD = "ago" -- case-insensitive, must match the whole keyword

-- Format by NLP camera make + model, used only for rolls that aren't in a
-- 35mm / Medium Format / Large Format folder
CAMERA_FORMATS = {
  ["Canon Rebel G"] = "35mm",
  ["Leica M7"] = "35mm",
  ["Olympus XA"] = "35mm",
  ["Rollei 35af"] = "35mm",
  ["Fujifilm GA645i"] = "Medium Format",
  ["Pentax 645nii"] = "Medium Format",
  ["Pentax 6x7"] = "Medium Format",
  ["Plaubel Makina 67"] = "Medium Format",
  ["Crown Graphic Speed Graphic"] = "Large Format",
  ["Polaroid 600SE (The GOOSE)"] = "Large Format",
}

-- Each run saves its counts here as JSON. AutoBloggerSync's "Send Film Roll Stats"
-- uploads it to autoblogger (Ghost draft "Film Roll Stats", served at /api/film-roll-stats
-- for the Yearly Image Stats pages), so keep the two paths in step.
STATS_FILE = LrPathUtils.child(LrPathUtils.getStandardFilePath('appData'), 'film_roll_stats.json')

-- Recursively gather every collection set under a parent, at any depth
local function findAllSetsUnder(parentSet)
  local allSets = {}
  for _, childSet in ipairs(parentSet:getChildCollectionSets()) do
    table.insert(allSets, childSet)
    local nested = findAllSetsUnder(childSet)
    for _, n in ipairs(nested) do
      table.insert(allSets, n)
    end
  end
  return allSets
end

-- Debug flag - set to true to see all metadata fields
local DEBUG_METADATA = false
local debugOutputDone = false

-- Helper function to debug all metadata fields
local function debugAllMetadata(photo)
  if debugOutputDone then return end
  debugOutputDone = true
  
  local debugInfo = "=== DEBUG: NLP Plugin Properties ===\n\n"
  debugInfo = debugInfo .. "Photo: " .. photo:getFormattedMetadata("fileName") .. "\n\n"
  
  -- Try to access NLP plugin properties (actual property names from NLPMetadataTagsetV3.lua)
  debugInfo = debugInfo .. "--- Testing NLP Plugin Properties ---\n"
  local nlpFields = {
    "nlpOriginalCameraMake",
    "nlpOriginalCameraModel",
    "nlpOriginalLensMake",
    "nlpOriginalLens",
    "nlpFilmStock",
    "nlpSource",
    "rollName",
    "rollID",
  }
  
  for _, fieldName in ipairs(nlpFields) do
    local status, value = LrTasks.pcall(function()
      return photo:getPropertyForPlugin("com.nate.photographic.negative", fieldName)
    end)
    if status and value and value ~= "" then
      debugInfo = debugInfo .. string.format("  %s = %s\n", fieldName, tostring(value))
    else
      debugInfo = debugInfo .. string.format("  %s = (empty)\n", fieldName)
    end
  end
  
  -- Also show camera-related raw metadata for comparison
  debugInfo = debugInfo .. "\n--- Camera/Make/Model in Raw Metadata ---\n"
  local rawMeta = photo:getRawMetadata()
  if rawMeta then
    for key, value in pairs(rawMeta) do
      local lowerKey = string.lower(tostring(key))
      if string.find(lowerKey, "camera") or string.find(lowerKey, "make") or string.find(lowerKey, "model") then
        debugInfo = debugInfo .. string.format("  %s = %s\n", tostring(key), tostring(value))
      end
    end
  end
  
  LrDialogs.message("NLP Metadata Debug", debugInfo, "info")
end

-- Helper function to safely get NLP metadata
local function getNLPMetadata(photo, fieldName)
  -- NLP uses searchable custom metadata fields in the catalog
  -- Plugin ID: com.nate.photographic.negative
  -- Property names: nlpOriginalCameraMake, nlpOriginalCameraModel
  local nlpFieldName = "nlpOriginal" .. fieldName:gsub("^%l", string.upper) -- CameraMake -> nlpOriginalCameraMake
  
  local status, value = LrTasks.pcall(function()
    return photo:getPropertyForPlugin("com.nate.photographic.negative", nlpFieldName)
  end)
  
  if status and value and value ~= "" then
    return value
  end
  
  return ""
end

-- Collect the ids of every photo tagged with the keyword, searching nested keywords too.
-- Asking the keyword for its photos once is far faster than reading each photo's keywords.
local function findPhotoIdsWithKeyword(keywords, keywordName, ids)
  local target = string.lower(keywordName)
  for _, keyword in ipairs(keywords) do
    if string.lower(keyword:getName()) == target then
      for _, photo in ipairs(keyword:getPhotos()) do
        ids[photo.localIdentifier] = true
      end
    end
    findPhotoIdsWithKeyword(keyword:getChildren(), keywordName, ids)
  end
  return ids
end

-- Rolls are named with a leading date, e.g. "2026.12.05: Leica M7: Kodak Portra 400"
local function rollYear(collectionName)
  return collectionName:match("^%s*(%d%d%d%d)[%.%-/]%d%d")
end

-- Add one roll to a {[stock] = {total, formats = {[format] = count}}} tally
local function addStock(tally, stock, isBW, format)
  local s = tally[stock]
  if not s then
    s = {total = 0, bw = isBW, formats = JsonEncode.object()}
    tally[stock] = s
  end
  s.total = s.total + 1
  s.formats[format] = (s.formats[format] or 0) + 1
end

-- The keyword that defines the roll, from the Smart Collection's own rules
-- ("Keywords contains dev-06.04-bw"), written the way SmugMug stores it:
-- lowercase without hyphens, underscores or spaces ("dev06.04bw"). autoblogger
-- finds the same codes on the published photos. nil when there is no such rule.
local function rollCode(coll)
  local ok, rules = LrTasks.pcall(function() return coll:getSearchDescription() end)
  if not ok or type(rules) ~= "table" then return nil end

  local function find(rule)
    if type(rule) ~= "table" then return nil end
    if rule.criteria == "keywords" and rule.operation ~= "noneOf"
        and type(rule.value) == "string" and rule.value ~= "" then
      return (rule.value:lower():gsub("[-_%s]", ""))
    end
    for _, nested in ipairs(rule) do
      local code = find(nested)
      if code then return code end
    end
    return nil
  end
  return find(rules)
end

local function anyPhotoInSet(photos, ids)
  for _, photo in ipairs(photos) do
    if ids[photo.localIdentifier] then
      return true
    end
  end
  return false
end

-- Background task
LrFunctionContext.postAsyncTaskWithContext("countSmartCollections", function(context)
  -- Without this, a runtime error ends the task with no message
  LrDialogs.attachErrorDialogToFunctionContext(context)
  logger:info("Count started")

  local catalog = LrApplication.activeCatalog()
  local topLevelSets = catalog:getChildCollectionSets()
  local filmScansSet = nil

  -- Find top-level 'Film Scans'
  for _, set in ipairs(topLevelSets) do
    if set:getName() == TOP_LEVEL_COLLECTION_NAME then
      filmScansSet = set
      break
    end
  end

  if not filmScansSet then
    LrDialogs.message("Error", "'" .. TOP_LEVEL_COLLECTION_NAME .. "' collection set not found.", "critical")
    return
  end

  -- Gather every collection set under Film Scans, at any depth, regardless of
  -- how it's organized (e.g. Imported vs Processed) - just count the smart collections.
  local allSets = findAllSetsUnder(filmScansSet)
  local results = {}

  local totalSmart = 0
  local totalBW = 0
  local totalC41 = 0
  local totalAgo = 0
  local cameraBreakdown = {}
  -- Per-year tallies (year from the roll name's date prefix), for the yearly stats pages
  local yearSummary = {}
  local undatedRolls = {}
  local stockSummary = {}
  local unknownStockRolls = {}
  local rollsJson = {}
  local uncodedRolls = {}

  local FORMAT_ORDER = {"35mm", "Medium Format", "Large Format"}
  local knownFormatSet = {}
  for _, f in ipairs(FORMAT_ORDER) do
    knownFormatSet[f] = true
  end

  -- Summed by top-level format group only, so "Imported" and "Processed"
  -- subfolders (or any other subgrouping) collapse into one entry per format.
  local formatSummary = {}
  local otherFormatOrder = {}

  local progress = LrProgressScope({title = "Counting Smart Collections", functionContext = context})

  local agoPhotoIds = findPhotoIdsWithKeyword(catalog:getKeywords(), AGO_KEYWORD, {})
  logger:info("Found AGO keyword photos")

  for setIndex, collSet in ipairs(allSets) do
    progress:setPortionComplete(setIndex - 1, #allSets)
    -- Build name path
    local namePath = collSet:getName()
    local parent = collSet:getParent()
    while parent and parent ~= filmScansSet do
      namePath = parent:getName() .. " > " .. namePath
      parent = parent:getParent()
    end

    -- Format group is whichever path segment contains a known format (e.g. 35mm / Medium Format / Large Format).
    -- Segments may have a sort-order prefix (e.g. "•35mm"), so match by substring, not exact equality.
    local formatGroup = namePath
    for segment in (namePath .. " > "):gmatch("(.-) > ") do
      if formatGroup == namePath then
        for _, f in ipairs(FORMAT_ORDER) do
          if string.find(segment, f, 1, true) then
            formatGroup = f
            break
          end
        end
      end
    end

    -- Count smart collections and gather camera data
    local bwCount = 0
    local c41Count = 0
    local agoCount = 0
    for _, coll in ipairs(collSet:getChildCollections()) do
      if coll:isSmartCollection() then
        local name = string.lower(coll:getName())
        local stock, stockIsBW = FilmStock.fromRollName(coll:getName())
        local isBW = stockIsBW or string.find(name, BLACK_AND_WHITE_STRING_MATCH) ~= nil
        if isBW then
          bwCount = bwCount + 1
        else
          c41Count = c41Count + 1
        end
        
        -- Get camera make and model from first photo in collection
        local photos = coll:getPhotos()

        local isAgo = anyPhotoInSet(photos, agoPhotoIds)
        local rollCameraKey = nil
        local rollFormat = formatGroup

        -- A roll counts once if any of its photos is tagged
        if isAgo then
          agoCount = agoCount + 1
          logger:info("AGO roll: " .. namePath .. " > " .. coll:getName())
        end

        if #photos > 0 then
          local cameraMake = ""
          local cameraModel = ""
          
          -- Try to find a photo with NLP metadata (check up to 5 photos)
          for i = 1, math.min(5, #photos) do
            local photo = photos[i]
            
            -- Debug metadata on first photo found
            if DEBUG_METADATA and i == 1 then
              debugAllMetadata(photo)
            end
            
            local make = getNLPMetadata(photo, 'CameraMake')
            local model = getNLPMetadata(photo, 'CameraModel')
            
            if make ~= "" or model ~= "" then
              cameraMake = make
              cameraModel = model
              break
            end
          end
          
          local cameraKey
          if cameraMake == "" and cameraModel == "" then
            cameraKey = "Unknown"
          else
            cameraKey = cameraMake .. " " .. cameraModel
            cameraKey = cameraKey:gsub("^%s+", ""):gsub("%s+$", "") -- trim whitespace
          end
          
          if not knownFormatSet[rollFormat] then
            rollFormat = CAMERA_FORMATS[cameraKey] or rollFormat
          end

          -- Initialize camera entry if needed
          if not cameraBreakdown[cameraKey] then
            cameraBreakdown[cameraKey] = {total = 0, bw = 0, c41 = 0, sources = {}, formatGroup = rollFormat}
          end

          -- Update counts
          cameraBreakdown[cameraKey].total = cameraBreakdown[cameraKey].total + 1
          if isBW then
            cameraBreakdown[cameraKey].bw = cameraBreakdown[cameraKey].bw + 1
          else
            cameraBreakdown[cameraKey].c41 = cameraBreakdown[cameraKey].c41 + 1
          end
          table.insert(cameraBreakdown[cameraKey].sources, namePath .. " > " .. coll:getName())
          rollCameraKey = cameraKey
        end

        if not formatSummary[rollFormat] then
          formatSummary[rollFormat] = {bw = 0, c41 = 0, ago = 0}
          if not knownFormatSet[rollFormat] then
            table.insert(otherFormatOrder, rollFormat)
          end
        end
        local formatCounts = formatSummary[rollFormat]
        local processKey = isBW and "bw" or "c41"
        formatCounts[processKey] = formatCounts[processKey] + 1
        if isAgo then formatCounts.ago = formatCounts.ago + 1 end

        if stock then
          addStock(stockSummary, stock, isBW, rollFormat)
        else
          table.insert(unknownStockRolls, namePath .. " > " .. coll:getName())
        end

        local year = rollYear(coll:getName())
        local code = rollCode(coll)
        if code then
          table.insert(rollsJson, {code = code, stock = stock, format = rollFormat, camera = rollCameraKey, year = year})
        else
          table.insert(uncodedRolls, namePath .. " > " .. coll:getName())
        end
        if year then
          local y = yearSummary[year]
          if not y then
            y = {bw = 0, c41 = 0, ago = 0, formats = JsonEncode.object(), cameras = JsonEncode.object(),
                 film_stocks = JsonEncode.object()}
            yearSummary[year] = y
          end
          local key = isBW and "bw" or "c41"
          y[key] = y[key] + 1
          if isAgo then y.ago = y.ago + 1 end
          if stock then addStock(y.film_stocks, stock, isBW, rollFormat) end

          local fmt = y.formats[rollFormat]
          if not fmt then
            fmt = {bw = 0, c41 = 0, total = 0, ago = 0}
            y.formats[rollFormat] = fmt
          end
          fmt[key] = fmt[key] + 1
          fmt.total = fmt.total + 1
          if isAgo then fmt.ago = fmt.ago + 1 end

          if rollCameraKey then
            local cam = y.cameras[rollCameraKey]
            if not cam then
              cam = {bw = 0, c41 = 0, total = 0}
              y.cameras[rollCameraKey] = cam
            end
            cam[key] = cam[key] + 1
            cam.total = cam.total + 1
          end
        else
          table.insert(undatedRolls, namePath .. " > " .. coll:getName())
        end
      end
    end

    local subtotal = bwCount + c41Count
    if subtotal > 0 then
      totalBW = totalBW + bwCount
      totalC41 = totalC41 + c41Count
      totalSmart = totalSmart + subtotal
      totalAgo = totalAgo + agoCount
    end
  end

  progress:done()
  logger:info(string.format("Count finished: %d rolls, %d developed by AGO", totalSmart, totalAgo))

  for _, f in ipairs(FORMAT_ORDER) do
    local s = formatSummary[f]
    if s then
      table.insert(results,
        string.format("%s:\n  B&W: %d\n  C41: %d\n  Total: %d\n  Developed by AGO: %d\n", f, s.bw, s.c41, s.bw + s.c41, s.ago)
      )
    end
  end
  for _, f in ipairs(otherFormatOrder) do
    local s = formatSummary[f]
    table.insert(results,
      string.format("%s:\n  B&W: %d\n  C41: %d\n  Total: %d\n  Developed by AGO: %d\n", f, s.bw, s.c41, s.bw + s.c41, s.ago)
    )
  end

  -- Group cameras by format (35mm / Medium Format / Large Format first, then alphabetically by camera name);
  -- cameras whose folder doesn't match a known format are listed last, without a header.
  local knownFormats = {}
  for _, f in ipairs(FORMAT_ORDER) do
    knownFormats[f] = {}
  end
  local otherCameras = {}

  for camera, counts in pairs(cameraBreakdown) do
    local item = {camera = camera, total = counts.total, bw = counts.bw, c41 = counts.c41, sources = counts.sources}
    if knownFormats[counts.formatGroup] then
      table.insert(knownFormats[counts.formatGroup], item)
    else
      table.insert(otherCameras, item)
    end
  end

  local function byCameraName(a, b) return a.camera < b.camera end
  for _, f in ipairs(FORMAT_ORDER) do
    table.sort(knownFormats[f], byCameraName)
  end
  table.sort(otherCameras, byCameraName)

  local function formatCameraLines(item)
    local lines = {string.format("%s: %d (%d|%d)", item.camera, item.total, item.c41, item.bw)}
    if item.camera == "Unknown" then
      table.insert(lines, "  Missing NLP camera metadata in:")
      for _, source in ipairs(item.sources) do
        table.insert(lines, "    - " .. source)
      end
    end
    return table.concat(lines, "\n")
  end

  local cameraSections = {}
  for _, f in ipairs(FORMAT_ORDER) do
    if #knownFormats[f] > 0 then
      local lines = {string.format("- %s -", f)}
      for _, item in ipairs(knownFormats[f]) do
        table.insert(lines, formatCameraLines(item))
      end
      table.insert(cameraSections, table.concat(lines, "\n"))
    end
  end
  if #otherCameras > 0 then
    local lines = {}
    for _, item in ipairs(otherCameras) do
      table.insert(lines, formatCameraLines(item))
    end
    table.insert(cameraSections, table.concat(lines, "\n"))
  end

  -- Final output
  local message = table.concat(results, "\n")
  message = message .. string.format(
    "\nGrand Total:\n  B&W: %d\n  C41: %d\n  Total Smart Collections (i.e. Total Rolls Developed): %d\n  Developed by AGO: %d",
    totalBW, totalC41, totalSmart, totalAgo
  )

  if #cameraSections > 0 then
    message = message .. "\n\nCamera Breakdown:\nCamera | Total (C41|B&W)\n" .. table.concat(cameraSections, "\n\n")
  else
    message = message .. "\n\nCamera Breakdown: No camera metadata found"
  end

  -- Film stocks, most used first
  local stocksJson = {}
  for stock, s in pairs(stockSummary) do
    table.insert(stocksJson, {name = stock, total = s.total, bw = s.bw, formats = s.formats})
  end
  table.sort(stocksJson, function(a, b)
    if a.total ~= b.total then return a.total > b.total end
    return a.name < b.name
  end)

  if #stocksJson > 0 then
    message = message .. "\n\nFilm Stocks:"
    for _, s in ipairs(stocksJson) do
      local parts = {}
      for _, f in ipairs(FORMAT_ORDER) do
        if s.formats[f] then table.insert(parts, f .. " " .. s.formats[f]) end
      end
      for _, f in ipairs(otherFormatOrder) do
        if s.formats[f] then table.insert(parts, f .. " " .. s.formats[f]) end
      end
      message = message .. string.format("\n%s: %d (%s)", s.name, s.total, table.concat(parts, ", "))
    end
  end
  if #unknownStockRolls > 0 then
    message = message .. "\n\nNo known film stock in the name (add it to FilmStock.lua):\n  - "
      .. table.concat(unknownStockRolls, "\n  - ")
  end

  if #uncodedRolls > 0 then
    message = message .. "\n\nNo keyword rule found (can't be matched to galleries):\n  - "
      .. table.concat(uncodedRolls, "\n  - ")
  end

  -- JSON summary for autoblogger (see STATS_FILE)
  local formatsJson = {}
  local function addFormatJson(f)
    local s = formatSummary[f]
    table.insert(formatsJson, {name = f, bw = s.bw, c41 = s.c41, total = s.bw + s.c41, ago = s.ago})
  end
  for _, f in ipairs(FORMAT_ORDER) do
    if formatSummary[f] then addFormatJson(f) end
  end
  for _, f in ipairs(otherFormatOrder) do
    addFormatJson(f)
  end

  local camerasJson = {}
  local unknownCameraRolls = {}
  local function addCameraJson(item, format)
    table.insert(camerasJson, {camera = item.camera, format = format, total = item.total, bw = item.bw, c41 = item.c41})
    if item.camera == "Unknown" then
      for _, source in ipairs(item.sources) do
        table.insert(unknownCameraRolls, source)
      end
    end
  end
  for _, f in ipairs(FORMAT_ORDER) do
    for _, item in ipairs(knownFormats[f]) do
      addCameraJson(item, f)
    end
  end
  for _, item in ipairs(otherCameras) do
    addCameraJson(item, nil)
  end

  local byYear = JsonEncode.object()
  for year, y in pairs(yearSummary) do
    byYear[year] = {
      total = y.bw + y.c41, bw = y.bw, c41 = y.c41, ago = y.ago,
      formats = y.formats, cameras = y.cameras, film_stocks = y.film_stocks,
    }
  end

  local json = JsonEncode.encode({
    generated_at = os.date("!%Y-%m-%dT%H:%M:%SZ"),
    source = "Lightroom Classic: Smart Collection Counter",
    collection_set = TOP_LEVEL_COLLECTION_NAME,
    totals = {total = totalSmart, bw = totalBW, c41 = totalC41, ago = totalAgo},
    formats = formatsJson,
    cameras = camerasJson,
    film_stocks = stocksJson,
    rolls = rollsJson,
    by_year = byYear,
    undated_rolls = undatedRolls,
    unknown_camera_rolls = unknownCameraRolls,
    unknown_stock_rolls = unknownStockRolls,
  })

  local saveNote
  local file, openError = io.open(STATS_FILE, "w")
  if file then
    file:write(json)
    file:close()
    logger:info("Saved counts to " .. STATS_FILE)
    saveNote = "Saved for AutoBlogger (send with AutoBlogger: Send Film Roll Stats):\n" .. STATS_FILE
  else
    logger:error("Could not save counts to " .. STATS_FILE .. ": " .. tostring(openError))
    saveNote = "Could not save counts to " .. STATS_FILE .. ": " .. tostring(openError)
  end

  LrDialogs.message("Smart Collections Breakdown", message .. "\n\n" .. saveNote, "info")
end)