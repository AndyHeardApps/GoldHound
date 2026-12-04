-- GoldHound: market values, sale rates, reagent and crafting costs.
local ADDON, ns = ...
local Pricing = {}
ns.Pricing = Pricing

local function Median(values)
  local n = #values
  if n == 0 then return nil end
  table.sort(values)
  if n % 2 == 1 then return values[(n + 1) / 2] end
  return (values[n / 2] + values[n / 2 + 1]) / 2
end

function Pricing.GetEntry(key)
  return ns.realm and ns.realm.prices[key] or nil
end

-- Median of the floor price seen in the most recent scans: the "typical" price.
-- The median is cached per history list and window size. Recording a point
-- appends a new table, so a changed newest point means the cache is stale.
local medianCache = setmetatable({}, { __mode = "k" })

function Pricing.HistoryMedian(key, minScans, maxScans)
  local e = Pricing.GetEntry(key)
  if not e or not e.h then return nil, 0 end
  local h = e.h
  local n = #h
  if n < (minScans or 1) then return nil, n end
  local size = maxScans or 10
  local c = medianCache[h]
  if not c or c.n ~= n or c.last ~= h[n] then
    c = { n = n, last = h[n] }
    medianCache[h] = c
  end
  local median = c[size]
  if median == nil then
    local values = {}
    for i = math.max(1, n - size + 1), n do values[#values + 1] = h[i].f or h[i].m end
    median = Median(values)
    c[size] = median
  end
  return median, n
end

-- What the item typically sells for: the median floor over recent scans.
function Pricing.Typical(key)
  return Pricing.HistoryMedian(key, 3)
end

-- The floor with depth: walking the listings from the cheapest upwards, the
-- unit price at which a small quantity is actually available. That is the
-- minimum unless the minimum is a lone listing with nothing behind it. The
-- quantity needed is the floor depth setting, or a share of the units listed
-- when the market is small, so a single listing still sets the floor for a
-- thinly traded item. `exclude` is a listing to leave out, the one you are
-- thinking of buying. Returns the floor and the number of listings behind it.
--
-- `total` and `n` are the units and listings with a buyout, `exclude` included,
-- when the caller already knows them; that skips a full pass over the listings,
-- which matters when this runs once per listing of an item with thousands.
function Pricing.FloorWithDepth(listings, exclude, total, n)
  if total then
    if exclude and exclude.buyout > 0 then total, n = total - exclude.count, n - 1 end
  else
    total, n = 0, 0
    for _, l in ipairs(listings) do
      if l.buyout > 0 and l ~= exclude then total = total + l.count; n = n + 1 end
    end
  end
  if n <= 0 then return nil, 0 end
  local s = ns.settings or {}
  local need = math.min(s.floorDepth or 3, math.max(1, total * (s.floorShare or 0.05)))
  local run, last = 0, nil
  for _, l in ipairs(listings) do -- sorted by unit price ascending
    if l.buyout > 0 and l ~= exclude then
      run = run + l.count
      last = l.unit
      if run >= need then return l.unit, n end
    end
  end
  return last, n
end

-- The current floor for an item from the latest scan or refresh, cached per
-- scan when no listing is excluded. Returns the floor and the number of
-- listings behind it, which decides whether the value is trustworthy.
-- The current listings for a key, or nil. While a full scan is reading
-- auctions the listings are half-built and unsorted, so nothing is priced from
-- them until the scan has stored its prices.
function Pricing.Listings(key)
  local scan = ns.scan
  if not scan or scan.wiped or not scan.byKey then return nil end
  return scan.byKey[key]
end

function Pricing.ScanReference(key, exclude)
  local agg = Pricing.Listings(key)
  if not agg then return nil, 0 end
  if agg.ref == nil then
    local total, n = 0, 0
    for _, l in ipairs(agg.listings) do
      if l.buyout > 0 then total = total + l.count; n = n + 1 end
    end
    local f = Pricing.FloorWithDepth(agg.listings, nil, total, n)
    agg.ref, agg.refN, agg.refQ = f or false, n, total
  end
  if exclude then
    -- A listing from an older copy of these listings is not in the list, so
    -- it must not be subtracted from the totals.
    if exclude.key ~= key then exclude = nil end
    return Pricing.FloorWithDepth(agg.listings, exclude, agg.refQ, agg.refN)
  end
  if agg.ref == false then return nil, 0 end
  return agg.ref, agg.refN or agg.n
end

-- True when a listing's owner is one of your characters on this realm, so it
-- is not something you can buy. Owner names may carry a "-Realm" suffix on
-- connected realms. The set is rebuilt when character records change.
local ownNames = nil
ns.On("CHARS_UPDATED", function() ownNames = nil end)

function Pricing.IsMine(owner)
  if not owner then return false end
  if not ownNames then
    ownNames = {}
    if ns.charName then ownNames[ns.charName] = true end
    -- Forever full names are "First Last"; a seller may also be written "First-Last".
    local function Add(name) ownNames[name] = true; ownNames[(name:gsub(" ", "-"))] = true end
    if ns.charName then Add(ns.charName) end
    for _, rec in pairs(ns.db and ns.db.chars or {}) do
      if rec.realm == ns.realmName and rec.name then Add(rec.name) end
    end
  end
  local mine = ownNames[owner]
  if mine == nil then
    -- Remember the answer for "Name-Realm" spellings too, so the pattern
    -- match runs once per seller rather than once per listing.
    mine = ownNames[owner:match("^[^-]+") or owner] or false
    ownNames[owner] = mine
  end
  return mine
end

-- What it costs right now to buy `qty` units (default 1), from the cheapest
-- current listings upwards. Returns the average unit price over those units,
-- the dearest unit price among them, how many units were available and a
-- source tag. With no current listings it falls back to the cheapest price
-- seen at the last scan, then to the market value. Your own listings are
-- skipped since you cannot buy them.
function Pricing.AcquireCost(key, qty)
  qty = qty or 1
  local agg = Pricing.Listings(key)
  if agg then
    local need, cost, dearest = qty, 0, nil
    for _, l in ipairs(agg.listings) do -- sorted by unit price ascending
      if l.buyout > 0 and not Pricing.IsMine(l.owner) then
        local take = math.min(l.count, need)
        cost = cost + take * l.unit
        dearest = l.unit
        need = need - take
        if need <= 0 then break end
      end
    end
    local got = qty - need
    if got > 0 then return cost / got, dearest, got, "listings" end
  end
  local e = Pricing.GetEntry(key)
  if e and e.m then return e.m, e.m, e.q or 0, "last scan" end
  local market = Pricing.GetMarket(key)
  if market then return market, market, 0, "market" end
  return nil
end

-- Best estimate of what one unit sells for right now: the current floor, but
-- never more than the typical price, since a spike may not last. When the
-- floor is well below typical the source says so; that is a reset candidate,
-- not a price to count on. Returns copper and a source tag.
function Pricing.GetMarket(key, exclude)
  local typical = Pricing.Typical(key)
  local floor = Pricing.ScanReference(key, exclude)
  if floor and typical then
    if floor < typical * (ns.settings.outlierRatio or 0.6) then return floor, "low floor" end
    if floor <= typical then return floor, "floor" end
    return typical, "typical"
  end
  if floor then return floor, "floor" end
  if typical then return typical, "typical" end
  local e = Pricing.GetEntry(key)
  if e and (e.f or e.m) then return e.f or e.m, "last scan" end
  return nil
end

-- True when there is enough data to trust the market value for a flip.
function Pricing.HasEvidence(key, exclude)
  local _, scans = Pricing.HistoryMedian(key, 1)
  if scans >= 3 then return true end
  local _, others = Pricing.ScanReference(key, exclude)
  return others >= (ns.settings.minEvidence or 2)
end

-- Quantity-weighted statistics over listings sorted by unit price ascending.
-- Returns nil when nothing has a buyout, else { m = lowest, f = floor with depth,
-- l = 25th percentile, d = median, u = 75th percentile, x = highest, a = mean,
-- q = units, n = listings }.
function Pricing.ListingStats(listings)
  local total, n = 0, 0
  for _, l in ipairs(listings) do
    if l.buyout > 0 then total = total + l.count; n = n + 1 end
  end
  if n == 0 or total <= 0 then return nil end
  local s = { q = total, n = n }
  local sum, run = 0, 0
  for _, l in ipairs(listings) do
    if l.buyout > 0 then
      s.m = s.m or l.unit
      sum = sum + l.unit * l.count
      run = run + l.count
      if not s.l and run >= total * 0.25 then s.l = l.unit end
      if not s.d and run >= total * 0.5 then s.d = l.unit end
      if not s.u and run >= total * 0.75 then s.u = l.unit end
      s.x = l.unit
    end
  end
  s.a = sum / total
  s.f = Pricing.FloorWithDepth(listings) or s.m
  return s
end

-- Appends a price history point to a price entry and trims it to the configured
-- size. The spread fields are left out when a single listing makes them all equal.
function Pricing.RecordHistory(e, s, now)
  e.h = e.h or {}
  local point = { t = now, m = s.m, q = s.q, n = s.n }
  if s.f and s.f ~= s.m then point.f = s.f end
  if s.n > 1 then
    point.a, point.d, point.l, point.u, point.x = ns.Round(s.a), s.d, s.l, s.u, s.x
  end
  table.insert(e.h, point)
  local size = ns.settings.historySize or 40
  while #e.h > size do table.remove(e.h, 1) end
end

function Pricing.GetMinBuyout(key)
  local e = Pricing.GetEntry(key)
  return e and e.m or nil
end

-- Units currently listed on the AH as of the last scan.
function Pricing.Listed(key)
  local e = Pricing.GetEntry(key)
  if not e then return 0 end
  if e.t and ns.realm.lastScan and e.t < ns.realm.lastScan then return 0 end
  return e.q or 0
end

-------------------------------------------------------------------------------
-- Sale rates (units per day), inferred from listings that vanished between scans
-- before they could have expired, plus your own mailbox invoices.
-------------------------------------------------------------------------------
local MIN_OBSERVED_HOURS = 12

-- Units sold across the whole market per day of observed time. s.w is the
-- real time observed; records from before it was kept have only s.hrs, the
-- sum of every listing's observed hours, which is converted with the number
-- of listings now up.
function Pricing.SaleRate(key)
  local s = ns.realm and ns.realm.sales[key]
  if not s then return nil end
  local hours = s.w
  if not hours then
    local p = ns.realm.prices and ns.realm.prices[key]
    hours = (s.hrs or 0) / math.max(1, p and p.n or 1)
  end
  if hours < MIN_OBSERVED_HOURS then return Pricing.RecordedRate(s) end
  return (s.u or 0) / hours * 24, hours
end

-- Fallback while too little time has been observed: units in the recorded
-- sales of the last two weeks, over the time those records span. Each scan
-- that saw sales keeps a record (up to SALE_RECORDS), so this undercounts
-- sales made while you were not scanning.
function Pricing.RecordedRate(s)
  local p = s and s.p
  if not p or #p < 3 then return nil end
  local now, window = time(), 14 * 86400
  local units, oldest, n = 0, now, 0
  for _, r in ipairs(p) do
    if now - (r.t or 0) < window then
      units, n = units + (r.c or 0), n + 1
      if r.t < oldest then oldest = r.t end
    end
  end
  if n < 3 then return nil end
  local span = #p >= 20 and math.max(now - oldest, 86400) or window
  return units / (span / 86400), span / 3600
end

function Pricing.OwnSaleRate(itemID)
  local l = ns.realm and ns.realm.ledger.items[itemID]
  if not l or not l.first or (l.n or 0) < 2 then return nil end
  local days = math.max(1, (time() - l.first) / 86400)
  return (l.units or 0) / days
end

-- Combined rate: inferred market rate when available, else your own sales.
function Pricing.Rate(key)
  local rate = Pricing.SaleRate(key)
  if rate then return rate, "market" end
  local own = Pricing.OwnSaleRate(ns.ItemIDFromKey(key))
  if own then return own, "yours" end
  return nil
end

-------------------------------------------------------------------------------
-- What buyers actually pay. Listed prices include stock that never sells, so
-- each scan with sales records the dearest unit price that sold (see
-- InferSales). The proven price is the median of those over the last two
-- weeks: the price a relist can expect to clear at, not the price people ask.
-------------------------------------------------------------------------------
local SALE_RECORDS, SALE_WINDOW = 20, 14 * 86400

function Pricing.RecordSalePrice(s, unit, units, now)
  s.p = s.p or {}
  table.insert(s.p, { t = now, x = math.floor(unit + 0.5), c = units })
  while #s.p > SALE_RECORDS do table.remove(s.p, 1) end
end

-- Median dearest-sold unit price and the number of scans it is based on, or
-- nil when fewer than `minScans` (default 3) recent scans saw a sale. Cached
-- per record list until a sale is recorded or the hour turns (records age out
-- of the window), since this runs for every candidate listing.
local provenCache = setmetatable({}, { __mode = "k" })

function Pricing.ProvenPrice(key, minScans)
  local s = ns.realm and ns.realm.sales[key]
  local p = s and s.p
  if not p then return nil, 0 end
  local now = time()
  local hour = math.floor(now / 3600)
  local c = provenCache[p]
  if not c or c.n ~= #p or c.last ~= p[#p] or c.hour ~= hour then
    local cutoff, values = now - SALE_WINDOW, {}
    for _, r in ipairs(p) do
      if r.t >= cutoff then values[#values + 1] = r.x end
    end
    c = { n = #p, last = p[#p], hour = hour, count = #values, median = Median(values) }
    provenCache[p] = c
  end
  if c.count < (minScans or 3) then return nil, c.count end
  return c.median, c.count
end

-------------------------------------------------------------------------------
-- Price trend. A floor below its recent median is either a dip that will
-- recover or a market that is falling; only the first is worth buying into.
-- The trend is the Theil-Sen slope of the floor over the stored history: the
-- median of the slopes between every pair of points at least an hour apart.
-- One-off dips and spikes barely move it, a steady decline does. Returned as
-- a fraction of the median price per day (-0.05 = falling 5% a day), with the
-- hours the history spans. Nil when the history covers under 12 hours.
-------------------------------------------------------------------------------
local trendCache = setmetatable({}, { __mode = "k" })
local MIN_TREND_HOURS, MAX_TREND_DAYS, TREND_BUCKETS = 12, 7, 12

function Pricing.Trend(key)
  local e = Pricing.GetEntry(key)
  if not e or not e.h then return nil end
  local h = e.h
  local n = #h
  local c = trendCache[h]
  if c and c.n == n and c.last == h[n] then return c.slope, c.hours end
  local cutoff = (h[n] and h[n].t or time()) - MAX_TREND_DAYS * 86400
  local first, last
  for i = 1, n do
    local p = h[i]
    if p.t and p.t >= cutoff and (p.f or p.m or 0) > 0 then
      first = first or p.t
      last = p.t
    end
  end
  local slope, hours = nil, first and (last - first) / 3600 or 0
  if hours >= MIN_TREND_HOURS then
    -- Points bunch up while auto-scanning, so they are first reduced to the
    -- median floor of each of up to 12 equal time buckets. That keeps the
    -- pairwise slopes to at most 66 and stops one busy hour dominating.
    local span = last - first
    local buckets = {}
    for i = 1, n do
      local p = h[i]
      local f = p.f or p.m
      if p.t and p.t >= cutoff and f and f > 0 then
        local b = math.min(TREND_BUCKETS, math.floor((p.t - first) / span * TREND_BUCKETS) + 1)
        local bucket = buckets[b]
        if not bucket then bucket = { ts = 0, fs = {} }; buckets[b] = bucket end
        bucket.ts = bucket.ts + p.t
        bucket.fs[#bucket.fs + 1] = f
      end
    end
    local ts, fs, all = {}, {}, {}
    for b = 1, TREND_BUCKETS do
      local bucket = buckets[b]
      if bucket then
        local count = #bucket.fs
        ts[#ts + 1] = bucket.ts / count
        local m = Median(bucket.fs)
        fs[#fs + 1] = m
        all[#all + 1] = m
      end
    end
    if #ts >= 4 then
      local slopes = {}
      for i = 1, #ts - 1 do
        for j = i + 1, #ts do
          local dt = ts[j] - ts[i]
          if dt >= 3600 then slopes[#slopes + 1] = (fs[j] - fs[i]) / dt * 86400 end
        end
      end
      local level, perDay = Median(all), Median(slopes)
      if perDay and level and level > 0 then slope = perDay / level end
    end
  end
  trendCache[h] = { n = n, last = h[n], slope = slope, hours = hours }
  return slope, hours
end

function Pricing.TrendText(slope)
  if not slope then return "|cff9d9d9dnot enough history|r" end
  local pct = slope * 100
  if pct <= -0.5 then return ("|cffff6060falling %.1f%%/day|r"):format(-pct) end
  if pct >= 0.5 then return ("|cff60ff60rising %.1f%%/day|r"):format(pct) end
  return "steady"
end

function Pricing.RateText(rate)
  if rate == nil then return "|cff9d9d9dunknown|r" end
  if rate >= 10 then return ("%d/day"):format(rate) end
  if rate >= 1 then return ("%.1f/day"):format(rate) end
  if rate > 0 then return ("%.2f/day"):format(rate) end
  return "0/day"
end

function Pricing.DaysToSell(rate, qty)
  if not rate or rate <= 0 then return nil end
  return (qty or 1) / rate
end

-------------------------------------------------------------------------------
-- Item values
-------------------------------------------------------------------------------
function Pricing.ItemValue(itemID)
  return Pricing.GetMarket(ns.KeyFor(itemID, 0))
end

function Pricing.GetVendorSell(itemID)
  local info = ns.ItemInfo(itemID)
  if not info then return nil end
  return info.sellPrice
end

function Pricing.VendorBuy(itemID)
  local price = ns.db.vendorBuy[itemID]
  if price then
    local meta = ns.db.vendorInfo[itemID]
    if meta and meta.limited then return nil end -- limited stock is not a reliable source
    return price
  end
  return ns.Data.VendorSeed[itemID]
end

-- Deposit estimate for listing items (8 hour duration) when the AH is closed.
function Pricing.DepositEstimate(itemID, qty)
  local sell = Pricing.GetVendorSell(itemID) or 0
  return sell * (qty or 1) * 0.20
end

-------------------------------------------------------------------------------
-- Reagent and crafting costs. A reagent costs the cheapest of: vendor price,
-- what the auction house charges for it right now, or crafting it yourself
-- with a recipe you know. Products are valued at market (see GetMarket), so
-- profit is current cost against the expected sale price.
-------------------------------------------------------------------------------
local recipesByOutput = nil

function Pricing.InvalidateRecipeIndex()
  recipesByOutput = nil
end

local function RecipeIndex()
  if recipesByOutput then return recipesByOutput end
  recipesByOutput = {}
  for recipeID, r in pairs(ns.db.recipes) do
    -- Only recipes a character on this realm knows; any of your characters will do.
    if r.out and r.complete and ns.Chars.WhoKnows(r) then
      recipesByOutput[r.out] = recipesByOutput[r.out] or {}
      table.insert(recipesByOutput[r.out], recipeID)
    end
  end
  return recipesByOutput
end

function Pricing.RecipesFor(itemID)
  return RecipeIndex()[itemID] or {}
end

-- Returns cost per unit, source ("vendor", "ah", "craft"), and detail (recipe ID for crafts).
-- `qty` is how many units are needed; the auction house leg averages the
-- cheapest listings that cover it. A craft with a cooldown (Mooncloth, a
-- transmute) is used only when characters with it ready can make all `qty`;
-- otherwise the item is bought (the craft is the last resort when it cannot
-- be bought at all). The Plan tab crafts what ready characters can and buys
-- the rest.
function Pricing.ReagentCost(itemID, depth, visited, qty)
  depth = depth or 0
  visited = visited or {}
  local best, source, detail
  local vendor = Pricing.VendorBuy(itemID)
  if vendor then best, source = vendor, "vendor" end
  local ah = Pricing.AcquireCost(ns.KeyFor(itemID, 0), qty or 1)
  if ah and (not best or ah < best) then best, source = ah, "ah" end
  if depth < 3 and not visited[itemID] then
    visited[itemID] = true
    local limited, limitedID
    for _, recipeID in ipairs(Pricing.RecipesFor(itemID)) do
      local craft = Pricing.CraftCost(recipeID, depth + 1, visited)
      if craft and craft.perUnit then
        if ns.Cooldowns.Is(recipeID) then
          local state = ns.Cooldowns.State(recipeID)
          local canMake = state and state.ready * (craft.avgOut or 1) or 0
          if canMake >= (qty or 1) and (not best or craft.perUnit < best) then
            best, source, detail = craft.perUnit, "craft", recipeID
          elseif not limited or craft.perUnit < limited then
            limited, limitedID = craft.perUnit, recipeID
          end
        elseif not best or craft.perUnit < best then
          best, source, detail = craft.perUnit, "craft", recipeID
        end
      end
    end
    if not best and limited then best, source, detail = limited, "craft", limitedID end
    visited[itemID] = nil
  end
  return best, source, detail
end

-- Cost of one craft of a recipe. Returns { total, perUnit, complete, reagents = {...} } or nil.
function Pricing.CraftCost(recipeID, depth, visited)
  return Pricing.RecipeCost(ns.db.recipes[recipeID], depth, visited)
end

-- Crafting stations: some recipes need something placed nearby (Forever's
-- camp stations such as the Alchemy Laboratory), which has to be bought or
-- crafted. One placement serves many crafts, so each craft carries the
-- station's price divided by the "Crafts per station" setting. Stations
-- without an item to price (an Anvil, a Forge) are free.
local CAMP_STATIONS = {
  ["Alchemy Laboratory"] = true, ["Fermenter"] = true, ["Mana Well"] = true, ["Anarchist's Workbench"] = true,
}

local function StationItem(name)
  local id = ns.ItemIDByName(name)
  if id then return id end
  for _, r in pairs(ns.db.recipes or {}) do
    if r.name == name and r.out then return r.out end
  end
  return nil
end

-- Price of a station by name: copper, item ID, source, detail; nil price
-- when it cannot be priced.
function Pricing.StationCost(name, depth, visited)
  local id = StationItem(name)
  if not id then return nil end
  local unit, source, detail = Pricing.ReagentCost(id, depth or 0, visited, 1)
  return unit, id, source, detail
end

-- Tooltip lines for the stations in a craft cost: { label, value } pairs.
function Pricing.StationLines(cost)
  local lines = {}
  for _, s in ipairs(cost and cost.stations or {}) do
    if s.price then
      table.insert(lines, { ("  %s (station)"):format(s.name), ("%s, spread over %d crafts: %s each"):format(ns.Money(s.price), s.batch, ns.Money(s.share)) })
    else
      table.insert(lines, { ("  %s (station)"):format(s.name), "|cff9d9d9dprice unknown, not counted|r" })
    end
  end
  return lines
end

-- True for a station that costs something to set up (or is known to).
function Pricing.IsPaidStation(name)
  return CAMP_STATIONS[name] or StationItem(name) ~= nil
end

-- Same as CraftCost, for any recipe record { reagents, qmin, qmax } (also the
-- unlearned recipes, which are not in ns.db.recipes).
function Pricing.RecipeCost(r, depth, visited)
  if not r or not r.reagents then return nil end
  local total, complete, parts = 0, true, {}
  for _, reagent in ipairs(r.reagents) do
    local itemID, qty = reagent[1], reagent[2] or 1
    local cost, source, detail = Pricing.ReagentCost(itemID, depth or 0, visited, qty)
    if cost then
      total = total + cost * qty
    else
      complete = false
    end
    table.insert(parts, { item = itemID, qty = qty, unit = cost, source = source, detail = detail })
  end
  if not complete and total == 0 then return nil end
  local stations
  for _, name in ipairs(r.requires or {}) do
    if Pricing.IsPaidStation(name) then
      local batch = math.max(1, math.floor(ns.settings.stationCrafts or 20))
      local price, id, source, detail = Pricing.StationCost(name, depth, visited)
      local share = price and price / batch or nil
      if share then total = total + share end
      stations = stations or {}
      table.insert(stations, { name = name, itemID = id, price = price, share = share, batch = batch, source = source, detail = detail })
    end
  end
  local avgOut = ((r.qmin or 1) + (r.qmax or r.qmin or 1)) / 2
  return { total = total, perUnit = total / math.max(avgOut, 0.0001), complete = complete, reagents = parts, avgOut = avgOut, stations = stations }
end

-- Expected auction value of the materials from disenchanting one item.
-- Returns total copper, a breakdown list, and whether any material price is unknown.
function Pricing.GetDisenchantValue(itemID)
  local info = ns.ItemInfo(itemID)
  if not info or not ns.Data.CanDisenchant(itemID, info) then return nil end
  local outcomes = ns.Data.Disenchant(info.quality, info.ilvl, info.classID)
  if not outcomes then return nil end
  local total, parts, missing = 0, {}, false
  for _, o in ipairs(outcomes) do
    local price = Pricing.GetMarket(tostring(o.item))
    if price then
      local avg = (o.min + o.max) / 2
      local value = price * avg * o.chance
      total = total + value
      table.insert(parts, { item = o.item, chance = o.chance, avg = avg, price = price, value = value })
    else
      missing = true
    end
  end
  if #parts == 0 then return nil end
  return total, parts, missing
end
