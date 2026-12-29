-- File > Plug-in Extras > Count Smart Collections in Film Scans: rolls by
-- format (B&W / C41) and by camera. Film stocks, AGO and chemistry, and the
-- stats file for AutoBlogger, are in Film Development Summary (FilmDevelopment.lua).

local LrApplication = import 'LrApplication'
local LrDialogs = import 'LrDialogs'
local LrFunctionContext = import 'LrFunctionContext'
local LrLogger = import 'LrLogger'

local RollScan = require 'RollScan'
local RollTally = require 'RollTally'

local logger = LrLogger('CountSmartCollections')
logger:enable('logfile')

local function cameraLines(item)
  local lines = {string.format("%s: %d (%d|%d)", item.camera, item.total, item.c41, item.bw)}
  if item.camera == "Unknown" then
    table.insert(lines, "  Missing NLP camera metadata in:")
    for _, source in ipairs(item.sources) do
      table.insert(lines, "    - " .. source)
    end
  end
  return table.concat(lines, "\n")
end

LrFunctionContext.postAsyncTaskWithContext("countSmartCollections", function(context)
  -- Without this, a runtime error ends the task with no message
  LrDialogs.attachErrorDialogToFunctionContext(context)
  logger:info("Count started")

  local rolls, scanError = RollScan.scan(LrApplication.activeCatalog(), context,
    {title = "Counting Smart Collections"})
  if not rolls then
    LrDialogs.message("Error", scanError, "critical")
    return
  end

  local formats = RollTally.formats(rolls)
  local totals = RollTally.totals(rolls)
  logger:info(string.format("Count finished: %d rolls", totals.total))

  local results = {}
  for _, f in ipairs(RollTally.formatOrder(rolls)) do
    local s = formats[f]
    table.insert(results, string.format("%s:\n  B&W: %d\n  C41: %d\n  Total: %d\n", f, s.bw, s.c41, s.total))
  end

  local message = table.concat(results, "\n") .. string.format(
    "\nGrand Total:\n  B&W: %d\n  C41: %d\n  Total Smart Collections (i.e. Total Rolls Developed): %d",
    totals.bw, totals.c41, totals.total
  )

  -- Grouped by format (35mm / Medium Format / Large Format first, alphabetically
  -- by camera within each); cameras outside those are listed last, without a header.
  local sections = {}
  for _, group in ipairs(RollTally.cameras(rolls)) do
    local lines = {}
    if group.format then table.insert(lines, string.format("- %s -", group.format)) end
    for _, item in ipairs(group.cameras) do
      table.insert(lines, cameraLines(item))
    end
    table.insert(sections, table.concat(lines, "\n"))
  end
  if #sections > 0 then
    message = message .. "\n\nCamera Breakdown:\nCamera | Total (C41|B&W)\n" .. table.concat(sections, "\n\n")
  else
    message = message .. "\n\nCamera Breakdown: No camera metadata found"
  end

  LrDialogs.message("Smart Collections Breakdown", message, "info")
end)
