-- Totals over RollScan's list of rolls. Plain Lua (no Lightroom SDK), so it
-- can be tested outside Lightroom: see tests/run.lua.

local JsonEncode = require 'JsonEncode'

local RollTally = {}

RollTally.FORMAT_ORDER = {"35mm", "Medium Format", "Large Format"}

local KNOWN_FORMATS = {}
for _, f in ipairs(RollTally.FORMAT_ORDER) do KNOWN_FORMATS[f] = true end

local function processKey(roll) return roll.isBW and "bw" or "c41" end

-- Formats that have rolls: 35mm / Medium Format / Large Format first, then
-- any others in the order they were found.
function RollTally.formatOrder(rolls)
  local seen, others = {}, {}
  for _, r in ipairs(rolls) do
    if not seen[r.format] then
      seen[r.format] = true
      if not KNOWN_FORMATS[r.format] then table.insert(others, r.format) end
    end
  end
  local order = {}
  for _, f in ipairs(RollTally.FORMAT_ORDER) do
    if seen[f] then table.insert(order, f) end
  end
  for _, f in ipairs(others) do table.insert(order, f) end
  return order
end

-- {[format] = {bw, c41, total, ago}}
function RollTally.formats(rolls)
  local out = {}
  for _, r in ipairs(rolls) do
    local s = out[r.format]
    if not s then
      s = {bw = 0, c41 = 0, total = 0, ago = 0}
      out[r.format] = s
    end
    s[processKey(r)] = s[processKey(r)] + 1
    s.total = s.total + 1
    if r.isAgo then s.ago = s.ago + 1 end
  end
  return out
end

function RollTally.totals(rolls)
  local t = {total = 0, bw = 0, c41 = 0, ago = 0}
  for _, r in ipairs(rolls) do
    t[processKey(r)] = t[processKey(r)] + 1
    t.total = t.total + 1
    if r.isAgo then t.ago = t.ago + 1 end
  end
  return t
end

-- Cameras grouped by format (in formatOrder), alphabetically within each:
-- {{format = "35mm", cameras = {{camera, format, total, bw, c41, sources}}}, ...}.
-- A camera belongs to the format of its first roll; cameras whose format isn't
-- one of the known three come last, in a group with format = nil.
function RollTally.cameras(rolls)
  local byCamera, list = {}, {}
  for _, r in ipairs(rolls) do
    if r.camera then
      local c = byCamera[r.camera]
      if not c then
        c = {camera = r.camera, format = r.format, total = 0, bw = 0, c41 = 0, sources = {}}
        byCamera[r.camera] = c
        table.insert(list, c)
      end
      c.total = c.total + 1
      c[processKey(r)] = c[processKey(r)] + 1
      table.insert(c.sources, r.path)
    end
  end

  local groups, other = {}, {format = nil, cameras = {}}
  for _, f in ipairs(RollTally.FORMAT_ORDER) do
    groups[f] = {format = f, cameras = {}}
  end
  for _, c in ipairs(list) do
    table.insert((groups[c.format] or other).cameras, c)
  end
  local out = {}
  local function byName(a, b) return a.camera < b.camera end
  for _, f in ipairs(RollTally.FORMAT_ORDER) do
    if #groups[f].cameras > 0 then
      table.sort(groups[f].cameras, byName)
      table.insert(out, groups[f])
    end
  end
  if #other.cameras > 0 then
    table.sort(other.cameras, byName)
    table.insert(out, other)
  end
  return out
end

-- Add one roll to a {[stock] = {total, bw, formats = {[format] = count}}} tally
local function addStock(tally, roll)
  local s = tally[roll.stock]
  if not s then
    s = {total = 0, bw = roll.isBW, formats = JsonEncode.object()}
    tally[roll.stock] = s
  end
  s.total = s.total + 1
  s.formats[roll.format] = (s.formats[roll.format] or 0) + 1
end

-- Film stocks, most used first: {{name, total, bw, formats}}, plus the paths of
-- rolls with no known stock in their name.
function RollTally.stocks(rolls)
  local tally, unknown = {}, {}
  for _, r in ipairs(rolls) do
    if r.stock then addStock(tally, r) else table.insert(unknown, r.path) end
  end
  local list = {}
  for name, s in pairs(tally) do
    table.insert(list, {name = name, total = s.total, bw = s.bw, formats = s.formats})
  end
  table.sort(list, function(a, b)
    if a.total ~= b.total then return a.total > b.total end
    return a.name < b.name
  end)
  return list, unknown
end

-- Per-year tallies (year from the roll name's date prefix), for the yearly
-- stats pages, plus the paths of rolls with no date.
function RollTally.byYear(rolls)
  local years, undated = {}, {}
  for _, r in ipairs(rolls) do
    if r.year then
      local y = years[r.year]
      if not y then
        y = {total = 0, bw = 0, c41 = 0, ago = 0, formats = JsonEncode.object(),
             cameras = JsonEncode.object(), film_stocks = JsonEncode.object()}
        years[r.year] = y
      end
      local key = processKey(r)
      y[key] = y[key] + 1
      y.total = y.total + 1
      if r.isAgo then y.ago = y.ago + 1 end
      if r.stock then addStock(y.film_stocks, r) end

      local fmt = y.formats[r.format]
      if not fmt then
        fmt = {bw = 0, c41 = 0, total = 0, ago = 0}
        y.formats[r.format] = fmt
      end
      fmt[key] = fmt[key] + 1
      fmt.total = fmt.total + 1
      if r.isAgo then fmt.ago = fmt.ago + 1 end

      if r.camera then
        local cam = y.cameras[r.camera]
        if not cam then
          cam = {bw = 0, c41 = 0, total = 0}
          y.cameras[r.camera] = cam
        end
        cam[key] = cam[key] + 1
        cam.total = cam.total + 1
      end
    else
      table.insert(undated, r.path)
    end
  end
  return years, undated
end

return RollTally
