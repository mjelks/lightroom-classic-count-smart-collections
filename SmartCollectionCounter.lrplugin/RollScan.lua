-- Reads every roll (Smart Collection) under Film Scans into a flat list that
-- both menu items work from:
--   Count Smart Collections in Film Scans (CountSmartCollections.lua)
--   Film Development Summary (FilmDevelopment.lua)
--
-- Each roll: {
--   name, path,          -- collection name; "•35mm > Processed > <name>"
--   format,              -- "35mm" / "Medium Format" / "Large Format" (or the set path)
--   camera,              -- NLP make + model, "Unknown" without it, nil for an empty roll
--   stock, isBW,         -- see FilmStock.lua
--   isAgo,               -- tagged AGO_KEYWORD or assumed (Ago.lua); only when scanned with ago = true
--   keyword, code,       -- the roll's keyword rule ("dev-06.04-bw") and as SmugMug stores it ("dev06.04bw")
--   year, date,          -- from the name's leading date: "2026", "2026-12-05"
-- }

local LrTasks = import 'LrTasks'
local LrDialogs = import 'LrDialogs'
local LrProgressScope = import 'LrProgressScope'

local FilmStock = require 'FilmStock'
local Ago = require 'Ago'

local RollScan = {}

RollScan.TOP_LEVEL_COLLECTION_NAME = "Film Scans"
RollScan.BLACK_AND_WHITE_STRING_MATCH = "bw" -- case-insensitive
RollScan.AGO_KEYWORD = "ago" -- case-insensitive, must match the whole keyword
RollScan.FORMAT_ORDER = {"35mm", "Medium Format", "Large Format"}

-- Format by NLP camera make + model, used only for rolls that aren't in a
-- 35mm / Medium Format / Large Format folder
RollScan.CAMERA_FORMATS = {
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

-- Debug flag - set to true to see all metadata fields
local DEBUG_METADATA = false
local debugOutputDone = false

-- Recursively gather every collection set under a parent, at any depth
local function findAllSetsUnder(parentSet)
  local allSets = {}
  for _, childSet in ipairs(parentSet:getChildCollectionSets()) do
    table.insert(allSets, childSet)
    for _, n in ipairs(findAllSetsUnder(childSet)) do
      table.insert(allSets, n)
    end
  end
  return allSets
end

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

local function anyPhotoInSet(photos, ids)
  for _, photo in ipairs(photos) do
    if ids[photo.localIdentifier] then
      return true
    end
  end
  return false
end

-- Rolls are named with a leading date, e.g. "2026.12.05: Leica M7: Kodak Portra 400"
function RollScan.rollDate(collectionName)
  local y, m, d = collectionName:match("^%s*(%d%d%d%d)[%.%-/](%d%d)[%.%-/](%d%d)")
  if y then return y, y .. "-" .. m .. "-" .. d end
  y = collectionName:match("^%s*(%d%d%d%d)[%.%-/]%d%d")
  return y, nil
end

-- The keyword that defines the roll, from the Smart Collection's own rules
-- ("Keywords contains dev-06.04-bw"), and the same written the way SmugMug
-- stores it: lowercase without hyphens, underscores or spaces ("dev06.04bw").
-- autoblogger finds those codes on the published photos. nil when there is no
-- such rule.
local function rollKeyword(coll)
  local ok, rules = LrTasks.pcall(function() return coll:getSearchDescription() end)
  if not ok or type(rules) ~= "table" then return nil end

  local function find(rule)
    if type(rule) ~= "table" then return nil end
    if rule.criteria == "keywords" and rule.operation ~= "noneOf"
        and type(rule.value) == "string" and rule.value ~= "" then
      return rule.value
    end
    for _, nested in ipairs(rule) do
      local value = find(nested)
      if value then return value end
    end
    return nil
  end
  local keyword = find(rules)
  if not keyword then return nil end
  keyword = keyword:gsub("^%s+", ""):gsub("%s+$", "")
  return keyword, (keyword:lower():gsub("[-_%s]", ""))
end

-- The roll's camera from the NLP metadata on its first few photos
local function rollCamera(photos)
  if #photos == 0 then return nil end
  for i = 1, math.min(5, #photos) do
    local photo = photos[i]
    if DEBUG_METADATA and i == 1 then
      debugAllMetadata(photo)
    end
    local make = getNLPMetadata(photo, 'CameraMake')
    local model = getNLPMetadata(photo, 'CameraModel')
    if make ~= "" or model ~= "" then
      return ((make .. " " .. model):gsub("^%s+", ""):gsub("%s+$", ""))
    end
  end
  return "Unknown"
end

-- Format group is whichever path segment contains a known format (e.g. 35mm / Medium Format / Large Format).
-- Segments may have a sort-order prefix (e.g. "•35mm"), so match by substring, not exact equality.
local function formatOfPath(namePath)
  for segment in (namePath .. " > "):gmatch("(.-) > ") do
    for _, f in ipairs(RollScan.FORMAT_ORDER) do
      if string.find(segment, f, 1, true) then
        return f, true
      end
    end
  end
  return namePath, false
end

-- Returns the list of rolls, or nil and an error message when there is no
-- Film Scans set. options.ago: also look up which rolls AGO developed.
function RollScan.scan(catalog, context, options)
  options = options or {}
  local filmScansSet = nil
  for _, set in ipairs(catalog:getChildCollectionSets()) do
    if set:getName() == RollScan.TOP_LEVEL_COLLECTION_NAME then
      filmScansSet = set
      break
    end
  end
  if not filmScansSet then
    return nil, "'" .. RollScan.TOP_LEVEL_COLLECTION_NAME .. "' collection set not found."
  end

  local progress = LrProgressScope({title = options.title or "Reading Film Scans", functionContext = context})
  local agoPhotoIds = options.ago and findPhotoIdsWithKeyword(catalog:getKeywords(), RollScan.AGO_KEYWORD, {}) or {}

  -- Gather every collection set under Film Scans, at any depth, regardless of
  -- how it's organized (e.g. Imported vs Processed) - just count the smart collections.
  local allSets = findAllSetsUnder(filmScansSet)
  local rolls = {}
  for setIndex, collSet in ipairs(allSets) do
    progress:setPortionComplete(setIndex - 1, #allSets)
    local namePath = collSet:getName()
    local parent = collSet:getParent()
    while parent and parent ~= filmScansSet do
      namePath = parent:getName() .. " > " .. namePath
      parent = parent:getParent()
    end
    local setFormat, knownFormat = formatOfPath(namePath)

    for _, coll in ipairs(collSet:getChildCollections()) do
      if coll:isSmartCollection() then
        local name = coll:getName()
        local stock, stockIsBW = FilmStock.fromRollName(name)
        local photos = coll:getPhotos()
        local camera = rollCamera(photos)
        local format = setFormat
        if not knownFormat and camera then
          format = RollScan.CAMERA_FORMATS[camera] or format
        end
        local keyword, code = rollKeyword(coll)
        local year, date = RollScan.rollDate(name)
        local roll = {
          name = name,
          path = namePath .. " > " .. name,
          format = format,
          camera = camera,
          stock = stock,
          isBW = stockIsBW or string.find(name:lower(), RollScan.BLACK_AND_WHITE_STRING_MATCH) ~= nil,
          isAgo = false,
          keyword = keyword,
          code = code,
          year = year,
          date = date,
        }
        if options.ago then
          roll.isAgo = Ago.assumed(roll) or anyPhotoInSet(photos, agoPhotoIds)
        end
        table.insert(rolls, roll)
      end
    end
  end
  progress:done()
  return rolls
end

return RollScan
