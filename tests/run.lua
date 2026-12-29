-- Tests for the plugin's plain-Lua modules (no Lightroom SDK needed).
-- Run from the repository root:  lua tests/run.lua

package.path = "SmartCollectionCounter.lrplugin/?.lua;" .. package.path

local Chemistry = require 'Chemistry'
local RollTally = require 'RollTally'
local FilmStock = require 'FilmStock'
local JsonEncode = require 'JsonEncode'
local Ago = require 'Ago'

local failures, count = 0, 0
local function test(name, fn)
  count = count + 1
  local ok, err = pcall(fn)
  if not ok then
    failures = failures + 1
    print("FAIL " .. name .. "\n     " .. tostring(err))
  end
end
local function eq(actual, expected, what)
  if actual ~= expected then
    error(string.format("%s: expected %s, got %s", what or "value", tostring(expected), tostring(actual)), 2)
  end
end

-- A roll as RollScan.scan returns it
local function roll(keyword, date, opts)
  opts = opts or {}
  return {
    name = date .. ": roll", path = "Film > " .. keyword, keyword = keyword,
    date = date, year = date:sub(1, 4), format = opts.format or "35mm",
    camera = opts.camera, stock = opts.stock, isBW = opts.bw or false, isAgo = opts.ago or false,
  }
end
-- n C41 rolls dev-<series>.<from..> on one date
local function rolls(list, series, from, to, date, opts)
  for n = from, to do
    table.insert(list, roll(string.format("dev-%s.%02d", series, n), date, opts))
  end
  return list
end

test("parse reads series and roll number", function()
  local s, n = Chemistry.parse("dev-06.04-bw")
  eq(s, "06", "series"); eq(n, 4, "number")
  s, n = Chemistry.parse("dev-03.08.bw")
  eq(s, "03", "series"); eq(n, 8, "number")
  eq(Chemistry.parse("dev-04-26-tmax"), nil, "dated B&W keyword")
  eq(Chemistry.parse(nil), nil, "no keyword")
end)

-- The 2026 catalog's shape: the end of 2025's kit, then packet, kit, packet...
local function year2026()
  local list = {}
  rolls(list, "09", 19, 42, "2026-01-09")
  rolls(list, "01", 1, 17, "2026-02-08")
  rolls(list, "02", 1, 46, "2026-03-16")
  table.insert(list, roll("dev-02.40-bw", "2026-06-13", {bw = true}))
  rolls(list, "03", 1, 18, "2026-07-17")
  table.insert(list, roll("dev-03.19-bw", "2026-08-18", {bw = true}))
  rolls(list, "05", 1, 12, "2026-11-09", {ago = true})
  rolls(list, "04", 1, 38, "2026-08-21")
  rolls(list, "06", 1, 9, "2026-12-18", {ago = true})
  table.insert(list, roll("dev-06.04-bw", "2026-12-18", {bw = true}))
  table.insert(list, roll("dev-04-26-tmax", "2026-04-26", {bw = true}))
  table.insert(list, roll("dev-09-02-bw", "2026-09-02", {bw = true}))
  return list
end

test("kits are in date order with their types", function()
  local c = Chemistry.kits(year2026())
  local got = {}
  for _, k in ipairs(c.kits) do
    table.insert(got, k.label .. "=" .. k.type .. (k.in_use and "*" or ""))
  end
  eq(table.concat(got, " "),
    "dev-09=kit dev-01=packet dev-02=kit dev-03=packet dev-04=kit dev-05=packet dev-06=kit*", "kits")
end)

test("kits count C41 rolls only; B&W never touches a kit", function()
  local c = Chemistry.kits(year2026())
  local k = {}
  for _, kit in ipairs(c.kits) do k[kit.series] = kit end
  eq(k["09"].first_number, 19, "dev-09 first"); eq(k["09"].last_number, 42, "dev-09 last")
  eq(k["09"].c41, 24, "dev-09 C41")
  eq(k["03"].c41, 18, "dev-03 C41"); eq(k["03"].last_number, 18, "dev-03 last")
  eq(k["03"].last_date, "2026-07-17", "dev-03.19-bw doesn't stretch the dates")
  eq(k["06"].c41, 9, "dev-06 C41"); eq(k["06"].ago, 9, "dev-06 AGO")
  eq(k["06"].bw, nil, "no B&W count")
  eq(#c.unassigned, 0, "unassigned")
end)

test("a series in use past the packet size is a kit, else the opposite of the last", function()
  local list = rolls({}, "01", 1, 30, "2026-01-01")
  rolls(list, "02", 1, 5, "2026-03-01")
  eq(Chemistry.kits(list).kits[2].type, "packet", "after a kit")
  rolls(list, "02", 6, 19, "2026-03-02")
  eq(Chemistry.kits(list).kits[2].type, "kit", "past 18 rolls")
  eq(Chemistry.kits(rolls({}, "07", 1, 3, "2026-01-01")).kits[1].type, "kit", "only series")
end)

test("C41 rolls without a dev number are reported", function()
  local c = Chemistry.kits({roll("film-x", "2026-01-01")})
  eq(#c.kits, 0, "kits"); eq(c.unassigned[1], "Film > film-x", "unassigned")
end)

test("forYear keeps the whole series' type and in-use flag", function()
  local list = rolls({}, "09", 1, 18, "2025-11-01")
  rolls(list, "09", 19, 42, "2026-01-09")
  rolls(list, "01", 1, 4, "2026-02-08")
  local all = Chemistry.kits(list)
  local y = Chemistry.forYear(list, "2026", all)
  eq(#y.kits, 2, "kits in 2026")
  eq(y.kits[1].first_number, 19, "2026 part of dev-09 starts at 19")
  eq(y.kits[1].c41, 24, "2026 rolls on dev-09")
  eq(y.kits[1].type, "kit", "dev-09 type")
  eq(y.kits[2].in_use, true, "dev-01 in use")
  eq(#Chemistry.forYear(list, "2025", all).kits, 1, "kits in 2025")
end)

test("a series reused later in the same catalog is a separate batch", function()
  -- January 2027 finishes 2026's dev-06; a new dev-06 starts in December 2027
  local list = rolls({}, "06", 10, 40, "2027-01-10")
  rolls(list, "06", 41, 42, "2027-02-20")              -- a slow month: still the same kit
  rolls(list, "01", 1, 15, "2027-03-01")
  rolls(list, "06", 1, 5, "2027-12-05")
  table.insert(list, roll("dev-06.05-bw", "2027-12-05", {bw = true}))
  local c = Chemistry.kits(list)
  local got = {}
  for _, k in ipairs(c.kits) do
    table.insert(got, string.format("%s:%d-%d:%d", k.label, k.first_number, k.last_number, k.c41))
  end
  eq(table.concat(got, " "), "dev-06:10-42:33 dev-01:1-15:15 dev-06:1-5:5", "batches")
  eq(c.kits[1].type, "kit", "January's dev-06"); eq(c.kits[3].in_use, true, "December's dev-06 in use")
  local y = Chemistry.forYear(list, "2027", c)
  eq(#y.kits, 3, "2027 batches"); eq(y.kits[3].first_date, "2027-12-05", "December batch")
end)

test("describe gives one line per kit", function()
  local k = Chemistry.kits(year2026()).kits[1]
  eq(Chemistry.describe(k), "dev-09 · 2.5L kit: 24 rolls, 19–42 (Jan 9)", "dev-09")
end)

test("tally counts formats, cameras and stocks", function()
  local list = {
    roll("dev-01.01", "2026-01-01", {camera = "Leica M7", stock = "Kodak Gold 200"}),
    roll("dev-01.02", "2026-01-01", {camera = "Leica M7", stock = "Kodak Gold 200", ago = true}),
    roll("dev-01.02-bw", "2026-01-01", {camera = "Plaubel Makina 67", stock = "Ilford HP5+",
      format = "Medium Format", bw = true}),
  }
  local t = RollTally.totals(list)
  eq(t.total, 3, "total"); eq(t.bw, 1, "bw"); eq(t.c41, 2, "c41"); eq(t.ago, 1, "ago")
  eq(RollTally.formats(list)["35mm"].ago, 1, "35mm AGO")
  eq(table.concat(RollTally.formatOrder(list), ","), "35mm,Medium Format", "format order")
  local groups = RollTally.cameras(list)
  eq(groups[1].cameras[1].camera, "Leica M7", "35mm camera"); eq(groups[1].cameras[1].c41, 2, "M7 C41")
  eq(groups[2].format, "Medium Format", "second group")
  local stocks = RollTally.stocks(list)
  eq(stocks[1].name, "Kodak Gold 200", "top stock"); eq(stocks[1].total, 2, "Gold rolls")
  local years = RollTally.byYear(list)
  eq(years["2026"].formats["Medium Format"].bw, 1, "year format B&W")
end)

test("FilmStock reads the stock from a roll name", function()
  local s, bw = FilmStock.fromRollName("2026.06.13: GA645i: Roll 5: Kentmere 400 @ 1600 : bw")
  eq(s, "Kentmere 400", "stock"); eq(bw, true, "B&W")
end)

test("JsonEncode writes the chemistry fields", function()
  eq(JsonEncode.encode({in_use = false, kits = {{c41 = 9}}}), '{"in_use":false,"kits":[{"c41":9}]}', "json")
end)

test("C41 rolls from dev-06 on (by date) are assumed AGO, B&W never", function()
  eq(Ago.assumed(roll("dev-06.01", "2026-12-18")), true, "dev-06.01")
  eq(Ago.assumed(roll("dev-09.19", "2026-01-09")), false, "January's dev-09")
  eq(Ago.assumed(roll("dev-05.06", "2026-11-22")), false, "before dev-06")
  eq(Ago.assumed(roll("dev-01.01", "2027-01-05")), true, "2027")
  eq(Ago.assumed(roll("dev-06.04-bw", "2026-12-18", {bw = true})), false, "B&W")
  eq(Ago.assumed({year = "2027"}), true, "2027 without a full date")
end)

test("payoff counts earlier catalogs once, then rolls after them", function()
  local list = rolls({}, "06", 1, 9, "2026-12-18", {ago = true})
  local needed, done, toGo = Ago.payoff(list)
  eq(needed, 62, "needed"); eq(done, 15, "2026 catalog"); eq(toGo, 47, "to go")
  list = rolls({}, "01", 1, 10, "2027-01-10", {ago = true})
  table.insert(list, roll("dev-01.10-bw", "2027-01-10", {bw = true}))
  _, done, toGo = Ago.payoff(list)
  eq(done, 25, "2027 catalog"); eq(toGo, 37, "to go in 2027")
  eq(select(3, Ago.payoff(rolls({}, "01", 1, 60, "2027-02-01", {ago = true}))), 0, "never below 0")
end)

print(string.format("%d tests, %d failures", count, failures))
os.exit(failures == 0 and 0 or 1)
