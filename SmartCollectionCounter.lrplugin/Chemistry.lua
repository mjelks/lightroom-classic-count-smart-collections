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
-- Only C41 rolls count. B&W rolls use their own chemistry and are left out
-- altogether: a B&W keyword numbered like a kit's (dev-02.40-bw) is just a note of
-- the darkroom session it was developed in.
--
-- Series numbers restart each year (dev-09 of 2025 was finished in January 2026,
-- then came dev-01), so one catalog can hold the same series twice: January 2027
-- finishes 2026's dev-06 (dev-06.10 on), and a new dev-06 may start in December
-- 2027. Within a series, a C41 roll starts a new batch when it comes more than
-- SPLIT_GAP_DAYS after the batch's last roll and its number doesn't go up (it
-- restarted, dev-06.01 after dev-06.40). A batch never sits that long mid-kit.

local Chemistry = {}

Chemistry.PACKET_MAX_ROLLS = 18
Chemistry.SPLIT_GAP_DAYS = 45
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

local function dayNumber(iso)
  local y, m, d = tostring(iso):match("^(%d%d%d%d)%-(%d%d)%-(%d%d)$")
  if not y then return nil end
  return os.time({year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12}) / 86400
end

local function newBatch(series)
  return {series = series, label = "dev-" .. series, c41 = 0, ago = 0}
end

local function addRoll(k, r, number)
  k.c41 = k.c41 + 1
  if r.isAgo then k.ago = k.ago + 1 end
  k.first_number = k.first_number and math.min(k.first_number, number) or number
  k.last_number = k.last_number and math.max(k.last_number, number) or number
  k.first_date = earlier(k.first_date, r.date)
  k.last_date = later(k.last_date, r.date)
end

-- Whether C41 roll r (number `number`) starts a new batch after batch k
local function restarts(k, r, number)
  local gap = r.date and k.last_date and dayNumber(r.date) and dayNumber(k.last_date)
    and (dayNumber(r.date) - dayNumber(k.last_date))
  if not gap or gap <= Chemistry.SPLIT_GAP_DAYS then return false end
  return number <= k.last_number
end

local function byFirstDate(a, b)
  if a.first_date ~= b.first_date then
    if not a.first_date then return false end
    if not b.first_date then return true end
    return a.first_date < b.first_date
  end
  return a.series < b.series
end

-- All the catalog's batches of C41 chemistry, oldest first, each with its type
-- ("kit" / "packet"), type_name, in_use (the newest only), C41 rolls, AGO count,
-- first/last roll numbers and first/last dates. Plus the C41 rolls with no dev
-- number, and batch_of[roll] for Chemistry.forYear.
function Chemistry.kits(rolls)
  local entries, unassigned = {}, {}
  for i, r in ipairs(rolls) do
    if not r.isBW then
      local series, number = Chemistry.parse(r.keyword)
      if series then
        table.insert(entries, {roll = r, series = series, number = number, index = i})
      else
        table.insert(unassigned, r.path)
      end
    end
  end
  -- Oldest first (undated last), so each batch grows in date order
  table.sort(entries, function(a, b)
    local da, db = a.roll.date, b.roll.date
    if da ~= db then
      if not da then return false end
      if not db then return true end
      return da < db
    end
    if a.number ~= b.number then return a.number < b.number end
    return a.index < b.index
  end)

  local list, current, batchOf = {}, {}, {}
  for _, e in ipairs(entries) do
    local k = current[e.series]
    if not k or restarts(k, e.roll, e.number) then
      k = newBatch(e.series)
      current[e.series] = k
      table.insert(list, k)
    end
    addRoll(k, e.roll, e.number)
    batchOf[e.roll] = k
  end
  table.sort(list, byFirstDate)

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
  return {kits = list, unassigned = unassigned, batch_of = batchOf}
end

-- The same for one year's rolls, each batch's type and in_use taken from `all`
-- (Chemistry.kits over every roll), since a batch can span two years.
function Chemistry.forYear(rolls, year, all)
  local byBatch, list = {}, {}
  for _, r in ipairs(rolls) do
    if r.year == year then
      local whole = all.batch_of[r]
      if whole then
        local k = byBatch[whole]
        if not k then
          k = newBatch(whole.series)
          k.type, k.type_name, k.in_use = whole.type, whole.type_name, whole.in_use
          byBatch[whole] = k
          table.insert(list, k)
        end
        addRoll(k, r, select(2, Chemistry.parse(r.keyword)))
      end
    end
  end
  table.sort(list, byFirstDate)
  return {kits = list}
end

-- "dev-09 · 2.5L kit · rolls 19–42 · 2026-01-09 – 2026-02-01: 24"
local MONTHS = {"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"}

-- "2026-01-09" -> "Jan 9" (with the year when it isn't the other end's year).
local function shortDate(iso, otherIso)
  local y, m, d = iso:match("^(%d+)-(%d+)-(%d+)$")
  if not y then return iso end
  local text = MONTHS[tonumber(m)] .. " " .. tonumber(d)
  if otherIso and otherIso:sub(1, 4) ~= y then text = text .. ", " .. y end
  return text
end

local function dateRange(first, last)
  if not first then return nil end
  if first == last or not last then return shortDate(first) end
  local fy, fm = first:sub(1, 4), first:sub(6, 7)
  if fy == last:sub(1, 4) and fm == last:sub(6, 7) then
    return shortDate(first) .. "–" .. tonumber(last:sub(9, 10))
  end
  return shortDate(first, last) .. " – " .. shortDate(last, first)
end

-- One short dialog line, e.g. "dev-09 · 2.5L kit: 24 rolls, 19–42 (Jan 9 – Feb 1)".
-- Roll numbers are shown only when the batch doesn't start at roll 1.
function Chemistry.describe(k)
  local text = string.format("%s · %s%s: %d %s", k.label, k.type_name, k.in_use and " (in use)" or "",
    k.c41, k.c41 == 1 and "roll" or "rolls")
  if k.first_number and k.first_number > 1 then
    text = text .. ", " .. (k.first_number == k.last_number and ("no. " .. k.first_number)
      or (k.first_number .. "–" .. k.last_number))
  end
  local dates = dateRange(k.first_date, k.last_date)
  if dates then text = text .. " (" .. dates .. ")" end
  return text
end

return Chemistry
