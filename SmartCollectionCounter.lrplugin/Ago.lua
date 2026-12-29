-- Rolls developed by AGO, and the AGO + tank payback. Plain Lua (no Lightroom SDK).
--
-- A roll counts as AGO when any of its photos has the AGO keyword (RollScan.AGO_KEYWORD),
-- or, so the keyword needn't be remembered, when it's a C41 roll dated ASSUME_FROM or
-- later: from dev-06 on, every C41 roll goes through the AGO. (By date, not series:
-- series numbers restart each year, so January 2026's dev-09 wasn't AGO.)

local Ago = {}

Ago.ASSUME_FROM = "2026-12-18" -- first dev-06 roll
Ago.ASSUME_FROM_YEAR = "2027"  -- for rolls whose name has a year but no full date

-- Payback point for the AGO and Paterson tank (chemistry per roll vs. lab
-- development; from the cost spreadsheet).
Ago.PAYOFF_ROLLS = 62
-- AGO rolls counted in earlier catalogs (one catalog per year), through
-- EARLIER_THROUGH_YEAR. Rolls in the open catalog dated in or before that year
-- aren't added again.
Ago.EARLIER_ROLLS = 15
Ago.EARLIER_THROUGH_YEAR = "2026"

function Ago.assumed(roll)
  if roll.isBW then return false end
  if roll.date then return roll.date >= Ago.ASSUME_FROM end
  return roll.year ~= nil and roll.year >= Ago.ASSUME_FROM_YEAR
end

-- needed, rolls so far, rolls to go (never below 0)
function Ago.payoff(rolls)
  local done = Ago.EARLIER_ROLLS
  for _, r in ipairs(rolls) do
    if r.isAgo and r.year and r.year > Ago.EARLIER_THROUGH_YEAR then
      done = done + 1
    end
  end
  return Ago.PAYOFF_ROLLS, done, math.max(0, Ago.PAYOFF_ROLLS - done)
end

return Ago
