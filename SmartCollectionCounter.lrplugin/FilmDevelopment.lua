-- File > Plug-in Extras > Film Development Summary: film stocks, rolls
-- developed by AGO, and C41 chemistry use by kit (see Chemistry.lua). Each run
-- also saves every count as JSON to STATS_FILE for the Yearly Image Stats pages.

local LrApplication = import 'LrApplication'
local LrDialogs = import 'LrDialogs'
local LrFunctionContext = import 'LrFunctionContext'
local LrLogger = import 'LrLogger'
local LrPathUtils = import 'LrPathUtils'

local JsonEncode = require 'JsonEncode'
local RollScan = require 'RollScan'
local RollTally = require 'RollTally'
local Chemistry = require 'Chemistry'
local Ago = require 'Ago'

local logger = LrLogger('CountSmartCollections')
logger:enable('logfile')

-- AutoBloggerSync's "Send Film Roll Stats" uploads this file to autoblogger
-- (Ghost draft "Film Roll Stats", served at /api/film-roll-stats for the
-- Yearly Image Stats pages), so keep the two paths in step.
STATS_FILE = LrPathUtils.child(LrPathUtils.getStandardFilePath('appData'), 'film_roll_stats.json')

-- One kit as saved in the JSON (no roll paths)
local function kitJson(k)
  return {
    series = k.series, label = k.label, type = k.type, type_name = k.type_name, in_use = k.in_use == true,
    c41 = k.c41, ago = k.ago,
    first_number = k.first_number, last_number = k.last_number,
    first_date = k.first_date, last_date = k.last_date,
  }
end
local function chemistryJson(c)
  local kits = {}
  for _, k in ipairs(c.kits) do table.insert(kits, kitJson(k)) end
  return {kits = kits}
end

local function statsJson(rolls, stocks, unknownStock, chemistry)
  local formatSummary = RollTally.formats(rolls)
  local formatsJson = {}
  for _, f in ipairs(RollTally.formatOrder(rolls)) do
    local s = formatSummary[f]
    table.insert(formatsJson, {name = f, bw = s.bw, c41 = s.c41, total = s.total, ago = s.ago})
  end

  local camerasJson, unknownCameraRolls = {}, {}
  for _, group in ipairs(RollTally.cameras(rolls)) do
    for _, c in ipairs(group.cameras) do
      table.insert(camerasJson, {camera = c.camera, format = group.format, total = c.total, bw = c.bw, c41 = c.c41})
      if c.camera == "Unknown" then
        for _, source in ipairs(c.sources) do table.insert(unknownCameraRolls, source) end
      end
    end
  end

  local rollsJson = {}
  for _, r in ipairs(rolls) do
    if r.code then
      table.insert(rollsJson, {code = r.code, stock = r.stock, format = r.format, camera = r.camera, year = r.year})
    end
  end

  local years, undated = RollTally.byYear(rolls)
  local byYear = JsonEncode.object()
  for year, y in pairs(years) do
    y.chemistry = chemistryJson(Chemistry.forYear(rolls, year, chemistry))
    byYear[year] = y
  end

  local totals = RollTally.totals(rolls)
  return JsonEncode.encode({
    generated_at = os.date("!%Y-%m-%dT%H:%M:%SZ"),
    source = "Lightroom Classic: Smart Collection Counter",
    collection_set = RollScan.TOP_LEVEL_COLLECTION_NAME,
    totals = totals,
    formats = formatsJson,
    cameras = camerasJson,
    film_stocks = stocks,
    chemistry = chemistryJson(chemistry),
    rolls = rollsJson,
    by_year = byYear,
    undated_rolls = undated,
    unknown_camera_rolls = unknownCameraRolls,
    unknown_stock_rolls = unknownStock,
  })
end

LrFunctionContext.postAsyncTaskWithContext("filmDevelopmentSummary", function(context)
  -- Without this, a runtime error ends the task with no message
  LrDialogs.attachErrorDialogToFunctionContext(context)
  logger:info("Film development summary started")

  local rolls, scanError = RollScan.scan(LrApplication.activeCatalog(), context,
    {title = "Reading film rolls", ago = true})
  if not rolls then
    LrDialogs.message("Error", scanError, "critical")
    return
  end

  local order = RollTally.formatOrder(rolls)
  local formats = RollTally.formats(rolls)
  local totals = RollTally.totals(rolls)
  local stocks, unknownStock = RollTally.stocks(rolls)
  local chemistry = Chemistry.kits(rolls)
  logger:info(string.format("Film development summary: %d rolls, %d developed by AGO, %d chemistry series",
    totals.total, totals.ago, #chemistry.kits))
  for _, r in ipairs(rolls) do
    if r.isAgo then logger:info("AGO roll: " .. r.path) end
  end

  local sections = {}

  if #stocks > 0 then
    -- C41 stocks, then B&W, each most-shot first (stocks is already sorted).
    local lines = {"Film Stocks:"}
    for _, group in ipairs({{label = "C41", bw = false}, {label = "B&W", bw = true}}) do
      local groupLines, groupTotal = {}, 0
      for _, s in ipairs(stocks) do
        if (s.bw and true or false) == group.bw then
          local parts = {}
          for _, f in ipairs(order) do
            if s.formats[f] then table.insert(parts, f .. " " .. s.formats[f]) end
          end
          table.insert(groupLines, string.format("  %s: %d (%s)", s.name, s.total, table.concat(parts, ", ")))
          groupTotal = groupTotal + s.total
        end
      end
      if #groupLines > 0 then
        table.insert(lines, string.format("\n--- %s: %d ---", group.label, groupTotal))
        for _, l in ipairs(groupLines) do table.insert(lines, l) end
      end
    end
    table.insert(sections, table.concat(lines, "\n"))
  end

  local ago = {"Developed by AGO:"}
  for _, f in ipairs(order) do
    table.insert(ago, string.format("  %s: %d", f, formats[f].ago))
  end
  local needed, _, toGo = Ago.payoff(rolls)
  table.insert(ago, string.format("  Rolls needed to pay off: %d", needed))
  table.insert(ago, string.format("  Rolls to go: %d", toGo))
  table.insert(ago, string.format("  Total: %d", totals.ago))
  table.insert(sections, table.concat(ago, "\n"))

  if #chemistry.kits > 0 then
    local lines = {"C41 Chemistry by Kit:"}
    local c41 = 0
    for _, k in ipairs(chemistry.kits) do
      table.insert(lines, "  " .. Chemistry.describe(k))
      c41 = c41 + k.c41
    end
    table.insert(lines, string.format("  Total: %d C41", c41))
    table.insert(lines, string.format("  Rolls developed: %d C41 + %d B&W = %d", totals.c41, totals.bw, totals.total))
    table.insert(sections, table.concat(lines, "\n"))
  end

  if #unknownStock > 0 then
    table.insert(sections, "No known film stock in the name (add it to FilmStock.lua):\n  - "
      .. table.concat(unknownStock, "\n  - "))
  end
  if #chemistry.unassigned > 0 then
    table.insert(sections, "C41 rolls with no dev-<series>.<roll> keyword (not on any kit):\n  - "
      .. table.concat(chemistry.unassigned, "\n  - "))
  end
  local uncoded = {}
  for _, r in ipairs(rolls) do
    if not r.code then table.insert(uncoded, r.path) end
  end
  if #uncoded > 0 then
    table.insert(sections, "No keyword rule found (can't be matched to galleries):\n  - "
      .. table.concat(uncoded, "\n  - "))
  end

  local file, openError = io.open(STATS_FILE, "w")
  if file then
    file:write(statsJson(rolls, stocks, unknownStock, chemistry))
    file:close()
    logger:info("Saved film roll stats for AutoBlogger (send with AutoBlogger: Send Film Roll Stats): " .. STATS_FILE)
    table.insert(sections, "To update the stats on the blog, run File > Plug-in Extras > AutoBlogger: Send Film Roll Stats.")
  else
    logger:error("Could not save film roll stats to " .. STATS_FILE .. ": " .. tostring(openError))
    table.insert(sections, "Could not save the stats for AutoBlogger to " .. STATS_FILE .. ": " .. tostring(openError))
  end

  LrDialogs.message("Film Development Summary", table.concat(sections, "\n\n"), "info")
end)
