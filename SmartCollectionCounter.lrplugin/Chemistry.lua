-- C41 chemistry use, from the rolls' dev keywords. Plain Lua (no Lightroom SDK).
--
-- Each C41 roll's keyword is dev-<series>.<roll>, e.g. dev-02.16: the 16th roll
-- through the chemistry of series 02. A new series starts with fresh chemistry,
-- either a whole 2.5L kit or a developer refresh packet (developer mixed up,
-- bleach and fixer topped up). A packet does PACKET_MAX_ROLLS rolls or fewer, a
-- kit more, so a finished series is a packet when its last C41 roll number is
-- PACKET_MAX_ROLLS or less. The series in use isn't finished: it's a kit once it
-- passes that, otherwise the opposite of the series before it (kit, packet, kit...).
--
-- A B&W roll developed in the same session carries the same number and a suffix
-- (dev-02.40-bw); it counts against the series as B&W, never as a C41 roll. B&W
-- rolls with any other keyword (dev-04-26-tmax) used separate chemistry.
--
-- Series numbers restart each year (dev-09 of 2025 was finished in January 2026,
-- then came dev-01), so they're assumed unique within one catalog.

local Chemistry = {}

Chemistry.PACKET_MAX_ROLLS = 18
Chemistry.TYPE_NAMES = {kit = "2.5L kit", packet = "Refresh packet"}

-- "dev-06.04-bw" -> "06", 4; nil for anything else
function Chemistry.parse(keyword)
  if type(keyword) ~= "string" then return nil end
  local series, number = keyword:lower():match("^%s*dev%-(%d+)%.(%d+)")
  if not series then return nil end
  return series, tonumber(number)
end

local function earlier(a, b)
  if not a then return b end
  if not b then return a end
  return a < b and a or b
end
local function later(a, b)
  if not a then return b end
  if not b then return a end
  return a > b and a or b
end

-- Group rolls by series. Returns the series in date order, the count of B&W
-- rolls on separate chemistry, and the paths of C41 rolls with no dev number.
local function group(rolls)
  local bySeries, list, separateBW, unassigned = {}, {}, 0, {}
  for _, r in ipairs(rolls) do
    local series, number = Chemistry.parse(r.keyword)
    if series then
      local k = bySeries[series]
      if not k then
        k = {series = series, label = "dev-" .. series, c41 = 0, bw = 0, total = 0, ago = 0}
        bySeries[series] = k
        table.insert(list, k)
      end
      k.total = k.total + 1
      if r.isAgo then k.ago = k.ago + 1 end
      if r.isBW then
        k.bw = k.bw + 1
      else
        k.c41 = k.c41 + 1
        k.first_number = k.first_number and math.min(k.first_number, number) or number
        k.last_number = k.last_number and math.max(k.last_number, number) or number
      end
      k.first_date = earlier(k.first_date, r.date)
      k.last_date = later(k.last_date, r.date)
    elseif r.isBW then
      separateBW = separateBW + 1
    else
      table.insert(unassigned, r.path)
    end
  end
  table.sort(list, function(a, b)
    if a.first_date ~= b.first_date then
      if not a.first_date then return false end
      if not b.first_date then return true end
      return a.first_date < b.first_date
    end
    return a.series < b.series
  end)
  return list, separateBW, unassigned
end

-- All the catalog's series, oldest first, each with its type ("kit" /
-- "packet"), type_name, in_use (the newest only), C41 and B&W counts, AGO
-- count, first/last C41 roll numbers and first/last dates. Plus the B&W rolls
-- on separate chemistry and the C41 rolls with no dev number.
function Chemistry.kits(rolls)
  local list, separateBW, unassigned = group(rolls)
  for i, k in ipairs(list) do
    local last = k.last_number or 0
    if i < #list then
      k.type = last <= Chemistry.PACKET_MAX_ROLLS and "packet" or "kit"
    else
      k.in_use = true
      if last > Chemistry.PACKET_MAX_ROLLS or i == 1 then
        k.type = "kit"
      else
        k.type = list[i - 1].type == "kit" and "packet" or "kit"
      end
    end
    k.type_name = Chemistry.TYPE_NAMES[k.type]
  end
  return {kits = list, bw_separate = separateBW, unassigned = unassigned}
end

-- The same for one year's rolls, the type and in_use of each series taken from
-- `all` (Chemistry.kits over every roll), since a series can span two years.
function Chemistry.forYear(rolls, year, all)
  local mine = {}
  for _, r in ipairs(rolls) do
    if r.year == year then table.insert(mine, r) end
  end
  local list, separateBW = group(mine)
  local known = {}
  for _, k in ipairs(all.kits) do known[k.series] = k end
  for _, k in ipairs(list) do
    local whole = known[k.series]
    k.type, k.type_name, k.in_use = whole.type, whole.type_name, whole.in_use
  end
  return {kits = list, bw_separate = separateBW}
end

-- "dev-09 · 2.5L kit · rolls 19–42 · 2026-01-09 – 2026-02-01: 24"
function Chemistry.describe(k)
  local parts = {k.label, k.type_name .. (k.in_use and ", in use" or "")}
  if k.first_number then
    table.insert(parts, k.first_number == k.last_number and ("roll " .. k.first_number)
      or ("rolls " .. k.first_number .. "–" .. k.last_number))
  end
  if k.first_date then
    table.insert(parts, k.first_date == k.last_date and k.first_date or (k.first_date .. " – " .. k.last_date))
  end
  return string.format("%s: %d", table.concat(parts, " · "), k.c41)
end

return Chemistry
