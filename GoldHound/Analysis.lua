-- GoldHound: turns scan, recipe, vendor and ledger data into concrete suggestions.
-- Every suggestion carries cost, profit (after the AH cut), ROI, sale rate and
-- a breakdown for its tooltip.
local ADDON, ns = ...
local A = {}
ns.Analysis = A

local Pricing, Chars = nil, nil
local cache = {}
local Start -- defined with the background job below
local buyable = setmetatable({}, { __mode = "k" }) -- see Buyable below

A.Labels = {
  flip = "Flip", reset = "Reset", snipe = "Snipe", vendor = "Vendor sell", disenchant = "Disenchant",
  recipe = "Recipe", vendorflip = "Vendor buy", craft = "Craft", restock = "Restock",
}

-------------------------------------------------------------------------------
-- Background computation. Working out every opportunity touches every listing
-- on the auction house, which takes seconds on a busy realm, and doing it in
-- one go froze the game each time anything changed (a scan, a refresh batch,
-- bags, money, item data arriving). Instead each category is computed in a
-- coroutine that runs for a few milliseconds per frame. While it runs, the
-- window keeps showing the previous rows ("stale"), and ANALYSIS_DIRTY fires
-- again when the new ones are ready.
-------------------------------------------------------------------------------
local BUDGET_MS = 8           -- work per frame
local stale = {}              -- last complete rows per category, shown while recomputing
local wanted = {}             -- categories asked for that no job is computing yet
local job                     -- { co, names = { [name] = true }, current, dirty }
local deadline = 0
local driver = CreateFrame("Frame")
local Compute = {}            -- category name -> function that computes and caches it

local Clock = debugprofilestop or function() return os.clock() * 1000 end

local function InJob()
  return job ~= nil and coroutine.running() == job.co
end

-- Called inside long loops: hands the rest of the frame back to the game once
-- this frame's budget is spent. Does nothing outside the background job.
local function Step()
  if job and Clock() > deadline and coroutine.running() == job.co then coroutine.yield() end
end

-- Iterates a table through a snapshot of its entries, so the table can change
-- while the job is paused without breaking the loop. The loop body must call
-- Step() itself: Lua 5.1 cannot yield from inside a for-loop iterator.
local function Snapshot(t)
  local keys, values, n = {}, {}, 0
  for k, v in pairs(t or {}) do n = n + 1; keys[n] = k; values[n] = v end
  local i = 0
  return function()
    i = i + 1
    if i > n then return nil end
    return keys[i], values[i]
  end
end

local function ScanKeys() return Snapshot(ns.scan and ns.scan.byKey) end

local function MoveToStale()
  for k, v in pairs(cache) do stale[k] = v end
  cache = {}
end

local function StopDriver()
  driver:SetScript("OnUpdate", nil)
end

local function Drive()
  if not job then StopDriver() return end
  if ns.scan and ns.scan.wiped then
    -- A new full scan has started; its listings are half-built. Drop the job
    -- and keep the previous rows until SCAN_COMPLETE asks again.
    job, wanted = nil, {}
    StopDriver()
    return
  end
  deadline = Clock() + BUDGET_MS
  local ok, err = coroutine.resume(job.co)
  if not ok then
    geterrorhandler()(err)
    -- Keep the last rows for the failed category so it is not retried every
    -- frame, and hand the categories it never reached to the next job.
    if job.current then cache[job.current] = stale[job.current] or {} end
    for name in pairs(job.names) do
      if not job.done[name] and name ~= job.current then wanted[name] = true end
    end
  end
  if not ok or coroutine.status(job.co) == "dead" then
    local dirty = job.dirty
    job = nil
    if dirty then MoveToStale() end -- data changed meanwhile: these rows are already old
    if next(wanted) then
      Start()
    else
      StopDriver()
    end
    ns.Fire("ANALYSIS_DIRTY")
  end
end

Start = function()
  local names = wanted
  wanted = {}
  buyable = setmetatable({}, { __mode = "k" })
  local this = { names = names, done = {} }
  job = this
  this.co = coroutine.create(function()
    for name in pairs(names) do
      this.current = name
      Compute[name]()
      this.done[name] = true
    end
    this.current = nil
  end)
  driver:SetScript("OnUpdate", function() ns.Perf.Run("analysis job slice", Drive) end)
end

local function Schedule(name)
  if ns.scan and ns.scan.wiped then return end
  if job and job.names[name] and not job.dirty then return end -- already on its way
  wanted[name] = true
  if not job then Start() end
end

-- True while opportunities are being recomputed in the background.
function A.Busy()
  return job ~= nil
end

function A.Invalidate()
  if ns.scan and ns.scan.wiped then return end -- keep the last rows until the scan completes
  if job then
    job.dirty = true
  else
    MoveToStale()
  end
  ns.Fire("ANALYSIS_DIRTY")
end

for _, ev in ipairs({ "SCAN_COMPLETE", "RECIPES_UPDATED", "VENDOR_UPDATED", "LEDGER_UPDATED", "CHARS_UPDATED", "INVENTORY_UPDATED" }) do
  ns.On(ev, function() ns.Debounce("analysis", 0.3, A.Invalidate) end)
end
-- Item data arrives in bursts of thousands after a scan; recompute rarely.
ns.On("ITEM_INFO", function() ns.Debounce("analysis-items", 4, A.Invalidate) end)

local function S() return ns.settings end

-- Rows cached under `name`. Inside the background job this returns nil so the
-- caller computes them; anywhere else a missing category is scheduled and the
-- previous rows (or none) are returned meanwhile. While a full scan is reading
-- auctions nothing is scheduled: the listings are half-built, so the previous
-- rows stay until SCAN_COMPLETE asks again.
local NONE = {}
local function Cached(name)
  if InJob() then return nil end
  if cache[name] then return cache[name] end
  Schedule(name)
  return stale[name] or NONE
end

-- A suggestion must clear both the flat minimum profit and the minimum return
-- on investment; either can be 0 to switch it off. Free things always pass ROI.
function A.Passes(profit, cost)
  local s = S()
  if not profit or profit < (s.minProfit or 0) then return false end
  local minRoi = s.minRoi or 0
  if minRoi <= 0 or not cost or cost <= 0 then return true end
  return profit / cost >= minRoi
end

local function Finish(t)
  Pricing = Pricing or ns.Pricing
  t.catLabel = A.Labels[t.cat] or t.cat
  if t.cost and t.cost > 0 and t.profit then t.roi = t.profit / t.cost end
  if t.key and not t.rate then t.rate, t.rateSource = Pricing.Rate(t.key) end
  if t.days == nil then t.days = Pricing.DaysToSell(t.rate, t.sellQty or t.qty or 1) end
  if t.t == nil and t.key then -- when the prices behind this row were seen
    local agg = ns.scan and ns.scan.byKey and ns.scan.byKey[t.key]
    if agg then t.t, t.refreshed = agg.t, agg.refreshed end
  end
  if t.overBudget == nil and t.cost then t.overBudget = t.cost > ns.Budget() end
  t.lines = t.lines or {}
  return t
end

local function ItemLines(t, listing)
  table.insert(t.lines, { "Buyout", ns.Money(listing.buyout) .. " (" .. ns.Money(listing.unit) .. " each)" })
  table.insert(t.lines, { "Time left", ns.TimeLeftText(listing.timeLeft) })
end

-------------------------------------------------------------------------------
-- Flips. For commodities the whole floor is one flip: every listing under the
-- discount threshold must be bought, or the rest keeps the price down. For
-- equipment each listing is separate, but competing listings are reported.
-------------------------------------------------------------------------------
-- The listings of an item you could buy, cheapest first, with running totals
-- of units and buyouts. Built once per item per analysis, so counting the
-- listings in a price range is two binary searches instead of a full pass for
-- every candidate listing.
local function Buyable(agg)
  local b = buyable[agg]
  if b then return b end
  b = { units = { [0] = 0 }, gold = { [0] = 0 }, unit = {} }
  local n = 0
  for _, l in ipairs(agg.listings) do
    if l.buyout > 0 and not Pricing.IsMine(l.owner) then
      n = n + 1
      b.unit[n] = l.unit
      b.units[n] = b.units[n - 1] + l.count
      b.gold[n] = b.gold[n - 1] + l.buyout
    end
  end
  b.n = n
  buyable[agg] = b
  return b
end

-- Index of the first buyable listing whose unit price is above `price`
-- (or at least `price` when `inclusive`), or n + 1 when there is none.
local function FirstAbove(b, price, inclusive)
  local lo, hi = 1, b.n + 1
  while lo < hi do
    local mid = math.floor((lo + hi) / 2)
    local u = b.unit[mid]
    if u > price or (inclusive and u == price) then hi = mid else lo = mid + 1 end
  end
  return lo
end

-- Buyable listings priced strictly between two unit prices: units, listings,
-- the lowest unit price among them and their combined buyout.
local function CompetitionLines(agg, fromUnit, toUnit)
  local b = Buyable(agg)
  local first = FirstAbove(b, fromUnit, false)
  local last = FirstAbove(b, toUnit, true) - 1
  if last < first then return 0, 0, nil, 0 end
  return b.units[last] - b.units[first - 1], last - first + 1, b.unit[first], b.gold[last] - b.gold[first - 1]
end

-------------------------------------------------------------------------------
-- Resale outlook, shared by flips, resets and snipes. Anything bought to sell
-- again has to clear three questions before it is suggested:
--  * Does it sell at all? The sale rate must be known (unless the "Allow
--    unknown sale rate" setting is on) and above zero.
--  * At what price? Never more than the proven price, the price buyers have
--    actually been paying (Pricing.ProvenPrice), since listed prices include
--    stock that sits unsold.
--  * How soon? Units listed under that price sell before yours, so days to
--    sell counts them too, and must be within "Max days to sell". When the
--    price is falling, the resale price is projected forward to when the
--    average unit would sell.
-- `base` is the market value to start from; `aheadFn(price)` returns the units
-- other sellers have listed below `price`. Returns nil when the item would not
-- realistically sell, else a table describing the outlook.
-------------------------------------------------------------------------------
local function Outlook(key, base, qty, aheadFn)
  local s = S()
  local rate, rateSource = Pricing.Rate(key)
  if rate == nil and not s.allowUnknownRate then return nil, "unknown sale rate" end
  if rate and rate <= 0 then return nil, "no sales seen" end
  local proven, provenScans = Pricing.ProvenPrice(key)
  local price = base
  if proven and proven < price then price = proven end
  local ahead = aheadFn and aheadFn(price) or 0
  local days = rate and (qty + ahead) / rate
  local maxDays = s.maxSellDays or 7
  if days and days > maxDays then return nil, "too slow" end
  local slope = Pricing.Trend(key)
  local resale = price
  if slope and slope < 0 then
    -- When the average unit of yours sells: after the queue, halfway through your own.
    local when = rate and (ahead + qty / 2) / rate or maxDays / 2
    resale = price * math.max(0.5, 1 + slope * when)
  end
  return {
    resale = resale, price = price, base = base, proven = proven, provenScans = provenScans,
    slope = slope, rate = rate, rateSource = rateSource, days = days, ahead = ahead,
  }
end

local function OutlookLines(o, lines)
  if o.proven then
    table.insert(lines, { ("Proven sale price (%d scans)"):format(o.provenScans), ns.Money(o.proven) .. " each" })
  else
    table.insert(lines, { "Proven sale price", "|cff9d9d9dnot enough sales seen|r" })
  end
  table.insert(lines, { "Price trend", Pricing.TrendText(o.slope) })
  if o.resale < o.price then
    table.insert(lines, { "Expected resale (trend applied)", ns.Money(o.resale) .. " each" })
  end
  table.insert(lines, { "Listed below that by others", ("%d units"):format(o.ahead or 0) })
  if not o.rate then
    table.insert(lines, { "Sale rate", "|cffff9900unknown: may not sell|r" })
  end
end

local function ApplyOutlook(t, o)
  t.rate, t.rateSource, t.days = o.rate, o.rateSource, o.days
  return t
end

-- The price to measure discounts against: market, but never above what buyers
-- have been paying.
local function Reference(key, market)
  local proven = Pricing.ProvenPrice(key)
  if proven and proven < market then return proven, true end
  return market, false
end

function A.Flips()
  local cached = Cached("flips")
  if cached then return cached end
  Pricing = ns.Pricing
  local rows, s = {}, S()
  local budget = ns.Budget()
  for key, agg in ScanKeys() do
    Step()
    if ns.IsCommodityKey(key) then
      local market, source = Pricing.GetMarket(key)
      if market and market > 0 and Pricing.HasEvidence(key) then
        local ref = Reference(key, market)
        local threshold = ref * (1 - s.flipDiscount)
        local cost, qty, n = 0, 0, 0
        for _, l in ipairs(agg.listings) do
          if l.buyout > 0 and not Pricing.IsMine(l.owner) then
            if l.unit <= threshold then
              cost, qty, n = cost + l.buyout, qty + l.count, n + 1
            else
              break
            end
          end
        end
        local o = qty > 0 and Outlook(key, market, qty, function(price) return (CompetitionLines(agg, threshold, price)) end)
        if o then
          local resale = o.resale * qty * (1 - s.ahCut)
          local profit = resale - cost
          if A.Passes(profit, cost) then
            local first = agg.listings[1]
            local itemID = agg.itemID
            local compUnits, compListings, compLow, compGold = CompetitionLines(agg, threshold, market)
            local clearCost = cost + compGold
            local lines = {
              { "Market value (" .. source .. ")", ns.Money(market) .. " each" },
            }
            OutlookLines(o, lines)
            table.insert(lines, { ("Buy all %d listings under"):format(n), ns.Money(threshold) .. " each" })
            table.insert(lines, { "Average buy price", ns.Money(cost / qty) .. " each" })
            table.insert(lines, { "Resale after cut", ns.Money(resale) })
            table.insert(lines, { "Your gold", ns.Money(budget) .. (cost > budget and " |cffff4444(not enough)|r" or "") })
            if compUnits > 0 then
              table.insert(lines, { "Also under market", ("%d units in %d listings from %s"):format(compUnits, compListings, ns.Money(compLow)) })
              table.insert(lines, { "To clear everything under market", ns.Money(clearCost) })
            else
              table.insert(lines, { "Also under market", "nothing" })
            end
            local maxUnit = threshold
            table.insert(rows, Finish(ApplyOutlook({
              cat = "flip", key = key, itemID = itemID, link = first.link, name = first.name, icon = first.icon,
              qty = qty, cost = cost, revenue = resale, profit = profit, market = o.resale, overBudget = cost > budget,
              competition = compUnits, clearCost = clearCost,
              action = { label = "Buy all", fn = function()
                ns.Buy.Commodity(itemID, qty, maxUnit, first.name, { expectedUnit = cost / qty, baseProfit = profit, profitAt = function(_, total) return resale - total end })
              end },
              lines = lines,
            }, o)))
          end
        end
      end
    else
      for _, l in ipairs(agg.listings) do
        Step()
        if l.buyout > 0 and not Pricing.IsMine(l.owner) then
          local market, source = Pricing.GetMarket(key, l)
          if market and market > 0 and Pricing.HasEvidence(key, l) then
            local ref = Reference(key, market)
            local o = l.unit <= ref * (1 - s.flipDiscount)
              and Outlook(key, market, l.count, function(price) return (CompetitionLines(agg, l.unit, price)) end)
            if o then
              local resale = o.resale * l.count * (1 - s.ahCut)
              local profit = resale - l.buyout
              if A.Passes(profit, l.buyout) then
                local compUnits, compListings = CompetitionLines(agg, l.unit, market)
                local lines = { { "Market value (" .. source .. ")", ns.Money(market) .. " each" } }
                OutlookLines(o, lines)
                table.insert(lines, { "Resale after cut", ns.Money(resale) })
                table.insert(lines, { "Others listed under market", compListings > 0 and ("%d listings (%d units)"):format(compListings, compUnits) or "none" })
                local t = Finish(ApplyOutlook({
                  cat = "flip", key = key, itemID = l.itemID, link = l.link, name = l.name, icon = l.icon,
                  qty = l.count, cost = l.buyout, revenue = resale, profit = profit, market = o.resale, listing = l,
                  competition = compUnits, overBudget = l.buyout > budget,
                  action = { label = "Buy", fn = function() ns.Buy.Listing(l, { baseProfit = profit, profitAt = function(_, total) return resale - total end }) end },
                  lines = lines,
                }, o))
                ItemLines(t, l)
                table.insert(rows, t)
              end
            end
          end
        end
      end
    end
  end
  table.sort(rows, function(a, b) return a.profit > b.profit end)
  cache.flips = rows
  return rows
end

-------------------------------------------------------------------------------
-- Price resets: buy every listing that would undercut the relist price, not
-- only the deeply discounted ones, so the relist actually holds. A reset bets
-- on the price coming back, so a market that is steadily falling (see
-- Pricing.Trend) is not one: the low floor is the new price. The relist price
-- is the history median, capped at the proven sale price and projected along
-- any milder decline.
-------------------------------------------------------------------------------
-- Buyable listings under `price`: their cost, units and count, the part at or
-- under `cheap`, and your own units under `price` (which sell before a relist).
local function CollectUnder(agg, price, cheap)
  local cost, qty, n, cheapCost, cheapQty, own = 0, 0, 0, 0, 0, 0
  for _, l in ipairs(agg.listings) do
    if l.buyout > 0 then
      if l.unit >= price then break end
      if Pricing.IsMine(l.owner) then
        own = own + l.count
      else
        cost, qty, n = cost + l.buyout, qty + l.count, n + 1
        if l.unit <= cheap then cheapCost, cheapQty = cheapCost + l.buyout, cheapQty + l.count end
      end
    end
  end
  return cost, qty, n, cheapCost, cheapQty, own
end

function A.Resets()
  local cached = Cached("resets")
  if cached then return cached end
  Pricing = ns.Pricing
  local rows, s = {}, S()
  local budget = ns.Budget()
  for key, agg in ScanKeys() do
    Step()
    if ns.IsCommodityKey(key) then
      local median, scans = Pricing.HistoryMedian(key, 3)
      -- Cheap test first: is anything buyable deeply under the median at all?
      local cheapest
      if median and median > 0 then
        for _, l in ipairs(agg.listings) do
          if l.buyout > 0 and not Pricing.IsMine(l.owner) then cheapest = l.unit break end
        end
      end
      if cheapest and cheapest <= median * (1 - s.resetDiscount) then
        local slope = Pricing.Trend(key)
        if not slope or slope >= -(s.maxDecline or 0.03) then
          local relist = Reference(key, median)
          local cost, qty, n, cheapCost, cheapQty, own = CollectUnder(agg, relist, relist * (1 - s.resetDiscount))
          local o = qty > 0 and cheapQty > 0 and Outlook(key, relist, qty, function() return own end)
          if o and o.resale < relist then
            -- Falling gently: only buy what still undercuts the projected relist.
            relist = o.resale
            cost, qty, n, cheapCost, cheapQty, own = CollectUnder(agg, relist, relist * (1 - s.resetDiscount))
            if qty == 0 or cheapQty == 0 then o = nil end
          end
          if o then
            local threshold = relist * (1 - s.resetDiscount)
            local avg = cost / qty
            local deposit = Pricing.DepositEstimate(agg.itemID, qty)
            local revenue = qty * relist * (1 - s.ahCut) - deposit
            local profit = revenue - cost
            if avg <= threshold and A.Passes(profit, cost) and cost <= budget then
              local first = agg.listings[1]
              local itemID = agg.itemID
              local maxUnit = relist
              local lines = {
                { ("Price history median (last %d scans)"):format(math.min(scans, 10)), ns.Money(median) .. " each" },
              }
              OutlookLines(o, lines)
              table.insert(lines, { ("Buy all %d listings under"):format(n), ns.Money(relist) .. " each" })
              table.insert(lines, { "Of which deeply discounted", ("%d units for %s"):format(cheapQty, ns.Money(cheapCost)) })
              table.insert(lines, { "Average buy price", ns.Money(avg) .. " each" })
              table.insert(lines, { "Relist at", ns.Money(relist) .. " each" })
              table.insert(lines, { "Estimated deposit", ns.Money(deposit) })
              table.insert(lines, { "Your gold", ns.Money(budget) })
              table.insert(rows, Finish(ApplyOutlook({
                cat = "reset", key = key, itemID = itemID, link = first.link, name = first.name, icon = first.icon,
                qty = qty, cost = cost, revenue = revenue, profit = profit, market = relist,
                action = { label = "Buy all", fn = function()
                  ns.Buy.Commodity(itemID, qty, maxUnit, first.name, { expectedUnit = avg, baseProfit = profit, profitAt = function(_, total) return revenue - total end })
                end },
                lines = lines,
              }, o)))
            end
          end
        end
      end
    end
  end
  table.sort(rows, function(a, b) return a.profit > b.profit end)
  cache.resets = rows
  return rows
end

-------------------------------------------------------------------------------
-- Snipes: auctions ending soon where the required bid is far below market.
-------------------------------------------------------------------------------
function A.Snipes()
  local cached = Cached("snipes")
  if cached then
    -- Short auctions end within minutes, so these rows expire on their own:
    -- after a minute they are recomputed in the background.
    if cached == cache.snipes and time() - (cache.snipesAt or 0) >= 60 then
      stale.snipes, cache.snipes = cached, nil
      Schedule("snipes")
    end
    return cached
  end
  Pricing = ns.Pricing
  local rows, s = {}, S()
  -- A "Short" auction has under this long left when seen; from older data it
  -- has already ended.
  local shortLife, now = ns.BandMinSeconds(1), time()
  for key, agg in ScanKeys() do
    Step()
    local fresh = agg.t and now - agg.t < shortLife
    for _, l in ipairs(fresh and agg.listings or NONE) do
      if l.timeLeft == 0 and not Pricing.IsMine(l.owner) and (l.minBid or 0) > 0 then
        local required = (l.bidAmount > 0) and (l.bidAmount + math.max(l.minIncrement, 1)) or l.minBid
        local market, source = Pricing.GetMarket(key, l)
        if market and market > 0 and Pricing.HasEvidence(key, l) then
          local ref = Reference(key, market)
          local o = required <= ref * l.count * (1 - s.flipDiscount) and Outlook(key, market, l.count, function(price)
            local units = CompetitionLines(agg, -1, price)
            if l.buyout > 0 and l.unit < price then units = units - l.count end
            return math.max(0, units)
          end)
          if o then
            local resale = o.resale * l.count * (1 - s.ahCut)
            local profit = resale - required
            if A.Passes(profit, required) then
              local lines = { { "Market value (" .. source .. ")", ns.Money(market) .. " each" } }
              OutlookLines(o, lines)
              table.insert(lines, { "Current bid", l.bidAmount > 0 and ns.Money(l.bidAmount) or "none" })
              table.insert(lines, { "Bid needed", ns.Money(required) })
              table.insert(lines, { "Buyout", l.buyout > 0 and ns.Money(l.buyout) or "none" })
              table.insert(lines, { "Note", "Ends soon; you must stay logged in to collect from the mailbox." })
              table.insert(rows, Finish(ApplyOutlook({
                cat = "snipe", key = key, itemID = l.itemID, link = l.link, name = l.name, icon = l.icon,
                qty = l.count, cost = required, revenue = resale, profit = profit, market = o.resale, listing = l,
                action = { label = "Bid", fn = function() ns.Buy.Bid(l, required) end },
                lines = lines,
              }, o)))
            end
          end
        end
      end
    end
  end
  table.sort(rows, function(a, b) return a.profit > b.profit end)
  cache.snipes, cache.snipesAt = rows, now
  return rows
end

-------------------------------------------------------------------------------
-- Arbitrage: listings worth more to a vendor or as disenchant materials.
-------------------------------------------------------------------------------
function A.Arbitrage()
  local cached = Cached("arbitrage")
  if cached then return cached end
  Pricing, Chars = ns.Pricing, ns.Chars
  local rows, s = {}, S()
  local enchanters = Chars.WithProfession("Enchanting")
  local deCache, deWho = {}, {}
  local function DE(itemID)
    local c = deCache[itemID]
    if c == nil then
      local value, parts, missing = Pricing.GetDisenchantValue(itemID)
      c = { value = value, parts = parts, missing = missing }
      deCache[itemID] = c
    end
    return c.value, c.parts, c.missing
  end
  for key, agg in ScanKeys() do
    Step()
    local info = ns.ItemInfo(agg.itemID)
    local commodity = ns.IsCommodityKey(key)
    -- Commodities: buying takes the cheapest units on the market, not a
    -- chosen listing, so there is one row per item covering only the units
    -- priced below what the vendor pays, and the purchase is capped there.
    if info and commodity and info.sellPrice > 0 then
      local sell = info.sellPrice
      local cost, qty, n, top = 0, 0, 0, nil
      for _, l in ipairs(agg.listings) do -- sorted by unit price ascending
        if l.buyout > 0 and not Pricing.IsMine(l.owner) then
          if l.unit >= sell then break end
          cost, qty, n, top = cost + l.buyout, qty + l.count, n + 1, l.unit
        end
      end
      local revenue = sell * qty
      local profit = revenue - cost
      if qty > 0 and A.Passes(profit, cost) then
        local first, itemID, name = agg.listings[1], agg.itemID, agg.name or info.name
        local t = Finish({
          cat = "vendor", key = key, itemID = itemID, link = info.link or first.link, name = name, icon = info.icon or first.icon,
          qty = qty, cost = cost, revenue = revenue, profit = profit, market = sell,
          rate = 1000000, rateSource = "vendor",
          action = { label = "Buy all", fn = function()
            ns.Buy.Commodity(itemID, qty, top, name, { expectedUnit = cost / qty, baseProfit = profit, cap = sell,
              profitAt = function(_, total) return revenue - total end })
          end },
          lines = {
            { "Vendor pays", ns.Money(sell) .. " each" },
            { ("Buy all %d listings under"):format(n), ns.Money(sell) .. " each" },
            { "Units", tostring(qty) },
            { "Average buy price", ns.Money(cost / qty) .. " each" },
            { "Dearest unit bought", ns.Money(top) },
          },
        })
        t.days = 0
        table.insert(rows, t)
      end
    end
    if info then
      for _, l in ipairs(agg.listings) do
        if l.buyout > 0 and not Pricing.IsMine(l.owner) then
          if info.sellPrice > 0 and not commodity then
            local profit = info.sellPrice * l.count - l.buyout
            if A.Passes(profit, l.buyout) then
              local t = Finish({
                cat = "vendor", key = key, itemID = l.itemID, link = l.link, name = l.name, icon = l.icon,
                qty = l.count, cost = l.buyout, revenue = info.sellPrice * l.count, profit = profit, listing = l,
                rate = 1000000, rateSource = "vendor",
                action = { label = "Buy", fn = function() ns.Buy.Listing(l, { baseProfit = profit, cap = info.sellPrice, profitAt = function(_, total) return info.sellPrice * l.count - total end }) end },
                lines = { { "Vendor pays", ns.Money(info.sellPrice) .. " each" } },
              })
              t.days = 0
              ItemLines(t, l)
              table.insert(rows, t)
            end
          end
          if #enchanters > 0 and info.quality >= 2 then
            local needed = ns.Data.DisenchantSkill(info.ilvl)
            local who = deWho[needed]
            if who == nil then
              who = Chars.CanDo("Enchanting", needed) or false
              deWho[needed] = who
            end
            if who then
              local value, parts, missing = DE(agg.itemID)
              if value and value > 0 then
                local revenue = value * l.count * (1 - s.ahCut)
                local profit = revenue - l.buyout
                if A.Passes(profit, l.buyout) then
                  local lines = { { "Expected materials", ns.Money(value) .. " per item" } }
                  for _, p in ipairs(parts) do
                    local mi = ns.ItemInfo(p.item)
                    table.insert(lines, { ("  %s x%.1f (%d%%)"):format(mi and mi.name or ("item " .. p.item), p.avg, p.chance * 100), ns.Money(p.price) .. " each" })
                  end
                  if missing then table.insert(lines, { "Note", "Some material prices unknown; value is a lower bound." }) end
                  table.insert(lines, { "Needs Enchanting", tostring(needed) })
                  local t = Finish({
                    cat = "disenchant", key = key, itemID = l.itemID, link = l.link, name = l.name, icon = l.icon,
                    who = who.name, qty = l.count, cost = l.buyout, revenue = revenue, profit = profit, listing = l,
                    action = { label = "Buy", fn = function() ns.Buy.Listing(l, { baseProfit = profit, profitAt = function(_, total) return revenue - total end }) end }, lines = lines,
                  })
                  ItemLines(t, l)
                  table.insert(rows, t)
                end
              end
            end
          end
        end
      end
    end
  end
  table.sort(rows, function(a, b) return a.profit > b.profit end)
  cache.arbitrage = rows
  return rows
end

-------------------------------------------------------------------------------
-- Recipes on the AH that a character of yours could learn and profit from.
-------------------------------------------------------------------------------
local function ProfitForRecipeItem(parsed, s)
  -- Materials come from the profession window when one of your characters has
  -- seen the recipe there (learned or not); the recipe item's tooltip is only
  -- a fallback, as its material line is often missing.
  local schematic = ns.Recipes.Schematic(parsed)
  local productID = schematic and schematic.out or ns.Recipes.ItemIDByName(parsed.product)
  if not productID then return nil, "product not priced yet" end
  local value = ns.Pricing.ItemValue(productID)
  if not value then return nil, "product not priced yet" end
  local reagents, avgOut = {}, 1
  if schematic then
    for _, r in ipairs(schematic.reagents) do
      local info = ns.ItemInfo(r[1])
      table.insert(reagents, { id = r[1], name = info and info.name or ("item " .. r[1]), qty = r[2] or 1 })
    end
    avgOut = ((schematic.qmin or 1) + (schematic.qmax or schematic.qmin or 1)) / 2
  else
    for _, r in ipairs(parsed.reagents or {}) do
      table.insert(reagents, { id = ns.Recipes.ItemIDByName(r.name), name = r.name, qty = r.qty })
    end
  end
  -- Without any materials the profit would be the full sale price.
  if #reagents == 0 then return nil, "materials unknown" end
  local cost, partial = 0, false
  local lines = {}
  for _, r in ipairs(reagents) do
    local unit, source = nil, nil
    if r.id then unit, source = ns.Pricing.ReagentCost(r.id, 0, nil, r.qty) end
    if unit then
      cost = cost + unit * r.qty
      table.insert(lines, { ("  %s x%d (%s)"):format(r.name, r.qty, source == "ah" and "AH" or source or "?"), ns.Money(unit * r.qty) })
    else
      partial = true
      table.insert(lines, { ("  %s x%d"):format(r.name, r.qty), "|cff9d9d9dunknown|r" })
    end
  end
  -- A material with no price would make the craft look free; leave it out.
  if partial and cost == 0 then return nil, "material prices unknown" end
  local revenue = value * avgOut * (1 - s.ahCut)
  return { productID = productID, value = value, avgOut = avgOut, cost = cost, partial = partial, profit = revenue - cost, lines = lines }
end

function A.Recipes()
  local cached = Cached("recipes")
  if cached then return cached end
  Pricing, Chars = ns.Pricing, ns.Chars
  local rows, s = {}, S()
  local best, known = {}, {}
  for _, r in pairs(ns.db.recipes or {}) do
    if r.prof and r.name then known[r.prof .. "\0" .. r.name] = true end
  end
  for key, agg in ScanKeys() do
    Step()
    local _, _, _, _, _, classID = C_Item.GetItemInfoInstant(agg.itemID)
    if classID == ns.Data.CLASS_RECIPE then
      for _, l in ipairs(agg.listings) do
        if l.buyout > 0 and not Pricing.IsMine(l.owner) and (not best[agg.itemID] or l.unit < best[agg.itemID].unit) then
          best[agg.itemID] = l
        end
      end
    end
  end
  for itemID, l in pairs(best) do
    local parsed = ns.Recipes.Parse(itemID)
    if parsed and parsed.prof and parsed.product then
      local who = Chars.CanDo(parsed.prof, parsed.skill)
      if who and not known[parsed.prof .. "\0" .. parsed.product] then
        local calc = ProfitForRecipeItem(parsed, s)
        if calc and A.Passes(calc.profit, calc.cost) then
          local payback = math.ceil(l.unit / calc.profit)
          local productKey = ns.KeyFor(calc.productID, 0)
          local lines = {
            { "Teaches", parsed.product },
            { "Requires", ("%s (%d), %s has %d"):format(parsed.prof, parsed.skill, who.name, who.skill) },
            { "Product sells for", ns.Money(calc.value) .. (calc.avgOut ~= 1 and (" each, makes %.1f"):format(calc.avgOut) or "") },
            { "Materials per craft", ns.Money(calc.cost) .. (calc.partial and " (partial)" or "") },
          }
          for _, line in ipairs(calc.lines) do table.insert(lines, line) end
          table.insert(lines, { "Profit per craft", ns.Money(calc.profit) })
          table.insert(lines, { "Crafts to pay back the recipe", tostring(payback) })
          table.insert(rows, Finish({
            cat = "recipe", key = productKey, itemID = itemID, link = l.link, name = l.name, icon = l.icon,
            who = who.name, qty = 1, cost = l.unit, revenue = calc.profit, profit = calc.profit, listing = l,
            payback = payback, action = { label = "Buy", fn = function() ns.Buy.Listing(l, { baseProfit = calc.profit * payback - l.unit, profitAt = function(_, total) return calc.profit * payback - total end }) end }, lines = lines,
          }))
        end
      end
    end
  end
  table.sort(rows, function(a, b) return a.profit > b.profit end)
  cache.recipes = rows
  return rows
end

-------------------------------------------------------------------------------
-- Vendor buys: limited-stock vendor items and vendor recipes that resell on the AH.
-------------------------------------------------------------------------------
function A.VendorFlips()
  local cached = Cached("vendorflips")
  if cached then return cached end
  Pricing = ns.Pricing
  local rows, s = {}, S()
  for itemID, price in Snapshot(ns.db.vendorBuy) do
    Step()
    local meta = ns.db.vendorInfo[itemID]
    if meta and (meta.limited or meta.classID == ns.Data.CLASS_RECIPE) then
      local key = ns.KeyFor(itemID, 0)
      local market = Pricing.GetMarket(key)
      if market and Pricing.HasEvidence(key) then
        local revenue = market * (1 - s.ahCut)
        local profit = revenue - price
        if A.Passes(profit, price) then
          local info = ns.ItemInfo(itemID)
          table.insert(rows, Finish({
            cat = "vendorflip", key = key, itemID = itemID, link = info and info.link, name = info and info.name or ("item " .. itemID),
            icon = info and info.icon, qty = 1, cost = price, revenue = revenue, profit = profit, market = market,
            lines = { { "Sold by", meta.where or "?" }, { "Stock", meta.limited and "limited" or "unlimited" }, { "Market value", ns.Money(market) } },
          }))
        end
      end
    end
  end
  table.sort(rows, function(a, b) return a.profit > b.profit end)
  cache.vendorflips = rows
  return rows
end

-------------------------------------------------------------------------------
-- Crafting: recipes your characters know whose product sells for more than the
-- cheapest way to get the materials (vendor, AH, or crafting intermediates).
-------------------------------------------------------------------------------
local function SourceText(part)
  if part.source == "vendor" then return "vendor" end
  if part.source == "ah" then return "AH" end
  if part.source == "craft" then
    local r = ns.db.recipes[part.detail]
    local who = r and ns.Chars.WhoKnows(r)
    return "craft: " .. (r and r.name or "?") .. (who and (" by " .. who) or "")
  end
  return "?"
end

function A.Crafts()
  local cached = Cached("crafts")
  if cached then return cached end
  Pricing, Chars = ns.Pricing, ns.Chars
  local rows, s = {}, S()
  for recipeID, r in Snapshot(ns.db.recipes) do
    Step()
    -- A cooldown craft is suggested only while a character has it ready.
    local cooldown = ns.Cooldowns.State(recipeID)
    if r.out and r.complete and not (cooldown and cooldown.ready == 0) then
      local who = Chars.WhoKnows(r)
      if who then
        local cost = Pricing.CraftCost(recipeID)
        local value = Pricing.ItemValue(r.out)
        if cost and value then
          local revenue = value * cost.avgOut * (1 - s.ahCut)
          local profit = revenue - cost.total
          if A.Passes(profit, cost.total) then
            local info = ns.ItemInfo(r.out)
            local key = ns.KeyFor(r.out, 0)
            -- Materials already in your bags and banks (any character on the
            -- realm), as a cost split for one craft and as whole crafts covered.
            local owned, toBuy, ownedCrafts, anyOwned, held = 0, 0, math.huge, false, {}
            for _, p in ipairs(cost.reagents) do
              local have = ns.Inventory.Count(p.item)
              held[p.item] = have
              if have > 0 then anyOwned = true end
              local used = math.min(have, p.qty)
              if p.unit then
                owned = owned + used * p.unit
                toBuy = toBuy + (p.qty - used) * p.unit
              end
              ownedCrafts = math.min(ownedCrafts, math.floor(have / p.qty))
            end
            if ownedCrafts == math.huge then ownedCrafts = 0 end
            local ownedFrac = cost.total > 0 and owned / cost.total or 0
            local matsText = ns.Money(cost.total) .. (cost.complete and "" or " (partial)")
            if anyOwned then matsText = matsText .. (" (owned %s, buy %s)"):format(ns.Money(owned), ns.Money(toBuy)) end
            local lines = {
              { "Sells for", ns.Money(value) .. (cost.avgOut ~= 1 and (" each, makes %.1f"):format(cost.avgOut) or "") },
              { "Listed now", tostring(Pricing.Listed(key)) },
              { "Materials per craft", matsText },
            }
            if ownedCrafts > 0 then
              table.insert(lines, { "Crafts from what you own", ("%d (materials worth %s)"):format(ownedCrafts, ns.Money(cost.total * ownedCrafts)) })
            end
            for _, p in ipairs(cost.reagents) do
              local mi = ns.ItemInfo(p.item)
              local have = held[p.item] or 0
              table.insert(lines, { ("  %s x%d (%s)%s"):format(mi and mi.name or ("item " .. p.item), p.qty, SourceText(p), have > 0 and (", have %d"):format(have) or ""), p.unit and ns.Money(p.unit * p.qty) or "|cff9d9d9dunknown|r" })
            end
            for _, line in ipairs(Pricing.StationLines(cost)) do table.insert(lines, line) end
            local planned = ns.UI and ns.UI.PlannedCrafts and ns.UI.PlannedCrafts(recipeID) or 0
            if planned > 0 then table.insert(lines, 1, { "In plan", planned .. " crafts" }) end
            if cooldown then
              table.insert(lines, 1, { "Cooldown", ("once every %s per character, %s"):format(ns.Cooldowns.Text(cooldown.duration), ns.Cooldowns.StateText(cooldown)) })
            end
            table.insert(rows, Finish({
              cat = "craft", key = key, recipeID = recipeID, itemID = r.out, link = info and info.link, name = r.name, icon = r.icon,
              prof = r.prof, who = who, qty = cost.avgOut, cost = cost.total, revenue = revenue, profit = profit, market = value,
              craftCost = cost, partial = not cost.complete,
              ownedCost = anyOwned and owned or nil, buyCost = anyOwned and toBuy or nil, ownedFrac = ownedFrac, ownedCrafts = ownedCrafts,
              action = { label = "Add", fn = function() ns.UI.ShowShopping(recipeID) end }, lines = lines,
            }))
          end
        end
      end
    end
  end
  table.sort(rows, function(a, b) return a.profit > b.profit end)
  cache.crafts = rows
  return rows
end

-- Cheapest known craft cost per unit for an item, for tooltips.
function A.CraftCostFor(itemID)
  local best
  for _, recipeID in ipairs(ns.Pricing.RecipesFor(itemID)) do
    local c = ns.Pricing.CraftCost(recipeID)
    if c and c.complete and (not best or c.perUnit < best.perUnit) then best = c end
  end
  return best
end

-------------------------------------------------------------------------------
-- Restock: things you have sold before that are now scarce on the AH.
-------------------------------------------------------------------------------
function A.Restock()
  local cached = Cached("restock")
  if cached then return cached end
  Pricing = ns.Pricing
  local rows, s = {}, S()
  for itemID, l in Snapshot(ns.realm.ledger.items) do
    Step()
    if (l.n or 0) >= 2 then
      local key = ns.KeyFor(itemID, 0)
      local listed = Pricing.Listed(key)
      if listed < (s.restockMin or 3) then
        local market = Pricing.GetMarket(key)
        local info = ns.ItemInfo(itemID)
        local avg = l.units > 0 and (l.net / l.units) or 0
        local craft = A.CraftCostFor(itemID)
        local cost = craft and craft.perUnit or nil
        local revenue = (market or avg) * (1 - s.ahCut)
        local profit = cost and (revenue - cost) or nil
        local recipeID = craft and ns.Pricing.RecipesFor(itemID)[1] or nil
        table.insert(rows, Finish({
          cat = "restock", key = key, itemID = itemID, link = info and info.link, name = l.name or (info and info.name) or ("item " .. itemID),
          icon = info and info.icon, qty = 1, cost = cost, revenue = revenue, profit = profit, market = market,
          listed = listed, sold = l.units, soldN = l.n, avg = avg,
          action = recipeID and { label = "Add", fn = function() ns.UI.ShowShopping(recipeID) end } or nil,
          lines = {
            { "You sold", ("%d units in %d sales"):format(l.units, l.n) },
            { "Your average net", ns.Money(avg) },
            { "Listed now", tostring(listed) },
            { "Market value", market and ns.Money(market) or "unknown" },
            { "Craft cost", cost and ns.Money(cost) or "no known recipe" },
            recipeID and ns.Cooldowns.Is(recipeID) and { "Cooldown", ("once every %s per character, %s"):format(ns.Cooldowns.Text(ns.Cooldowns.State(recipeID).duration), ns.Cooldowns.StateText(ns.Cooldowns.State(recipeID))) } or nil,
          },
        }))
      end
    end
  end
  table.sort(rows, function(a, b) return (a.profit or 0) > (b.profit or 0) end)
  cache.restock = rows
  return rows
end

-------------------------------------------------------------------------------
-- All buy-side opportunities together, optionally filtered by category.
-------------------------------------------------------------------------------
function A.Opportunities(filter)
  local out = {}
  local sources = {
    flip = A.Flips, reset = A.Resets, snipe = A.Snipes, arbitrage = A.Arbitrage, recipe = A.Recipes, vendorflip = A.VendorFlips,
  }
  for cat, fn in pairs(sources) do
    if not filter or filter == "all" or filter == cat then
      for _, row in ipairs(fn()) do table.insert(out, row) end
    end
  end
  table.sort(out, function(a, b) return (a.profit or 0) > (b.profit or 0) end)
  return out
end

Compute.flips, Compute.resets, Compute.snipes = A.Flips, A.Resets, A.Snipes
Compute.arbitrage, Compute.recipes, Compute.vendorflips = A.Arbitrage, A.Recipes, A.VendorFlips
Compute.crafts, Compute.restock = A.Crafts, A.Restock
