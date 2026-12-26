-- Works out a roll's film stock from its Smart Collection name, e.g.
-- "2026.12.05: Leica M7: Kodak Portra 400" -> "Kodak Portra 400".

local FilmStock = {}

-- Checked in order, first match wins. Patterns run on the lowercased name.
--   label: the stock's name; the speed typed in the roll name is added to it
--   speed: used when the roll name has none (only for stocks sold in one speed)
--   fixed: the label is complete, never add a speed
--   bw:    black & white, whether or not the roll name says "bw"
local STOCKS = {
  {pattern = "portra", label = "Kodak Portra"}, -- before gold: "Kodak Gold Portra 400" is Portra
  {pattern = "ektar", label = "Kodak Ektar", speed = "100"},
  {pattern = "%f[%w]gold%f[%W]", label = "Kodak Gold", speed = "200"},
  {pattern = "ultra ?max", label = "Kodak UltraMax", speed = "400"},
  {pattern = "pro ?image", label = "Kodak ProImage", speed = "100"},
  {pattern = "kodacolor", label = "Kodacolor"},
  {pattern = "ektachrome", label = "Kodak Ektachrome"},
  {pattern = "vision", label = "Kodak Vision"},
  {pattern = "ektapan", label = "Kodak Ektapan", bw = true},
  {pattern = "t%-?max", label = "Kodak TMax", bw = true},
  {pattern = "tri%-?x", label = "Kodak Tri-X", speed = "400", bw = true},
  {pattern = "double%-? ?x", label = "CineStill Double-X", fixed = true, bw = true},
  {pattern = "cinestill", label = "CineStill"},
  {pattern = "fujicolor", label = "Fujicolor"},
  {pattern = "superia", label = "Fujifilm Superia"},
  {pattern = "velvia", label = "Fujifilm Velvia"},
  {pattern = "provia", label = "Fujifilm Provia", speed = "100"},
  {pattern = "acros", label = "Fujifilm Acros", speed = "100", bw = true},
  {pattern = "phoenix ii%f[%W]", label = "Harman Phoenix II", fixed = true},
  {pattern = "phoenix", label = "Harman Phoenix", speed = "200"},
  {pattern = "hp5", label = "Ilford HP5+", fixed = true, bw = true},
  {pattern = "fp4", label = "Ilford FP4+", fixed = true, bw = true},
  {pattern = "ortho plus", label = "Ilford Ortho Plus", speed = "80", bw = true},
  {pattern = "delta", label = "Ilford Delta", bw = true},
  {pattern = "kentmere", label = "Kentmere", bw = true},
  {pattern = "monopan", label = "Leica Monopan", speed = "50", bw = true},
  {pattern = "frankenstein", label = "FPP Frankenstein", speed = "200", bw = true},
  {pattern = "flic ?film", label = "Flic Film"},
}

-- The same film sold under two names, counted as one stock. Keyed by the full
-- name with speed, so other Kodacolor speeds stay separate.
local SAME_FILM = {
  ["Kodacolor 100"] = "Kodacolor/ProImage 100",
  ["Kodak ProImage 100"] = "Kodacolor/ProImage 100",
}

local SPEEDS = {}
for _, s in ipairs({25, 50, 64, 80, 100, 125, 160, 200, 250, 320, 400, 500, 640, 800, 1600, 3200}) do
  SPEEDS[tostring(s)] = true
end

-- The box speed after the stock's name ("400", "50D", "800T"). Anything after
-- "@" is the speed it was shot at, not the film's.
local function boxSpeed(rest)
  rest = rest:gsub("@.*", "")
  for number, suffix in rest:gmatch("%f[%w](%d+)([dt]?)%f[%W]") do
    if SPEEDS[number] then return number .. suffix:upper() end
  end
  return nil
end

-- Returns the stock's name and whether it is black & white, or nil when the
-- name has no known stock.
function FilmStock.fromRollName(rollName)
  local name = string.lower(rollName)
  for _, stock in ipairs(STOCKS) do
    local _, last = name:find(stock.pattern)
    if last then
      local speed = not stock.fixed and (boxSpeed(name:sub(last + 1)) or stock.speed)
      local label = speed and (stock.label .. " " .. speed) or stock.label
      return SAME_FILM[label] or label, stock.bw == true
    end
  end
  return nil, false
end

return FilmStock
