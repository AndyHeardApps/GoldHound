-- GoldHound: full auction house scans, price history and sale-rate inference.
local ADDON, ns = ...
local Scan = {}
ns.Scan = Scan

local BATCH = 150
local state = { running = false, byKey = {}, byName = {}, total = 0 }
ns.scan = state

local frame = CreateFrame("Frame")

ns.RegisterEvent("AUCTION_HOUSE_SHOW", function()
  ns.ahOpen = true
  ns.Fire("AH_OPEN")
end)

ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function()
  ns.ahOpen = false
  if state.running then Scan.Abort("Auction house closed before the scan finished.") end
  ns.Fire("AH_CLOSED")
end)

-- A scan that has made no progress for this long is treated as dead, so a
-- lost event or an error can never block scanning for the rest of the session.
local STUCK_AFTER = 300

function Scan.CanStart(force)
  if not ns.realm then return false, "Not ready yet." end
  if not ns.ahOpen then return false, "Open the auction house first." end
  if state.running and GetTime() - (state.progressAt or state.startedAt or 0) > STUCK_AFTER then
    Scan.Abort(("The previous scan stopped responding while %s and was reset."):format(state.phase or "running"))
  end
  if state.running then return false, ("A scan is already running (%s)."):format(state.phase or "?") end
  if ns.Refresh and ns.Refresh.IsRunning() then return false, "Wait for the craft refresh to finish (or /gh refresh stop)." end
  if ns.Buy and ns.Buy.IsBusy() then return false, "Wait for the purchase to finish." end
  if not (C_AuctionHouse and C_AuctionHouse.ReplicateItems) then
    return false, "This client has no C_AuctionHouse.ReplicateItems, so full scans are not possible."
  end
  local last = ns.realm.lastScan or 0
  local wait = (last + (ns.settings.scanCooldown or 900)) - time()
  if wait > 0 and not force then
    return false, ("Next scan in %d min %d s (use /gh scan force to try anyway)."):format(math.floor(wait / 60), wait % 60)
  end
  return true
end

function Scan.IsRunning()
  return state.running
end

-- Seconds until the local scan cooldown allows another scan (0 when ready).
function Scan.CooldownRemaining()
  if not ns.realm then return 0 end
  local wait = ((ns.realm.lastScan or 0) + (ns.settings.scanCooldown or 900)) - time()
  return wait > 0 and wait or 0
end

function Scan.Status(text)
  state.status = text
  state.progressAt = GetTime()
  ns.Fire("SCAN_STATUS", text)
end

-------------------------------------------------------------------------------
-- Diagnostics. While the request is out, auction house and error events are
-- recorded so a failure can say what actually happened instead of guessing.
-------------------------------------------------------------------------------
local REQUEST_TIMEOUT = 120
local DIAG_EVENTS = {
  "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT", "AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED",
  "AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED", "AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED",
  "AUCTION_HOUSE_THROTTLED_SYSTEM_READY", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_SHOW_NOTIFICATION",
  "AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", "AUCTION_HOUSE_DISABLED", "UI_ERROR_MESSAGE",
  "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN",
}
local diagFrame = CreateFrame("Frame")

local function Seen(name)
  for _, e in ipairs(state.diag or {}) do
    if e.event == name then return e end
  end
end


local function WatchDiagnostics(on)
  for _, e in ipairs(DIAG_EVENTS) do
    if on then pcall(diagFrame.RegisterEvent, diagFrame, e) else pcall(diagFrame.UnregisterEvent, diagFrame, e) end
  end
end

local function Ago(t)
  if not t then return "never" end
  local d = time() - t
  if d < 60 then return ("%ds ago"):format(d) end
  return ("%d min ago"):format(math.floor(d / 60))
end

-- Explains a request the server never answered, from the events seen meanwhile.
local function NoReplyReason()
  local blocked = Seen("ADDON_ACTION_BLOCKED") or Seen("ADDON_ACTION_FORBIDDEN")
  if blocked then
    return ("The game blocked GoldHound from calling %s. The scan request probably has to come from a click now: press the Scan button rather than relying on auto-scan or a macro."):format(blocked.args[2] or "the scan function")
  end
  local err = Seen("AUCTION_HOUSE_SHOW_ERROR")
  if err then return ("The auction house reported error %s in reply to the scan request."):format(err.args[1] or "?") end
  if Seen("AUCTION_HOUSE_DISABLED") then return "The auction house is disabled on this realm right now." end
  local note = Seen("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION") or Seen("AUCTION_HOUSE_SHOW_NOTIFICATION")
  if note then return ("The auction house answered with notification %s instead of auction data."):format(table.concat(note.args, " ")) end
  if Seen("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED") then
    return "The auction house dropped the scan request because it was busy with other requests. Wait a few seconds and scan again."
  end
  local ui = Seen("UI_ERROR_MESSAGE")
  local uiText = ui and (" The game also showed the error: " .. (ui.args[2] or ui.args[1] or "?") .. ".") or ""
  if Seen("AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED") and not Seen("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT") then
    return "The scan request was queued but never sent; the auction house stayed busy." .. uiText
  end
  return ("No auction data arrived within %d seconds and the client reported no error.%s This is usually the server's full-scan limit: one full scan per about 15 minutes per account, shared with your other characters and with other addons that scan (Auctionator, TSM). GoldHound's last scan on this realm finished %s."):format(
    REQUEST_TIMEOUT, uiText, Ago(ns.realm and ns.realm.lastScan))
end

diagFrame:SetScript("OnEvent", function(_, event, ...)
  if not state.diag then return end
  local args = {}
  for i = 1, select("#", ...) do args[i] = tostring((select(i, ...))) end
  -- Blocked actions name the addon first; only ours matter.
  if (event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN") and args[1] ~= ADDON then return end
  if #state.diag < 30 then
    table.insert(state.diag, { event = event, args = args, after = GetTime() - (state.startedAt or GetTime()) })
  end
  ns.Debug("scan diag", event, table.concat(args, ", "))
  -- A blocked request will never be answered; say so now rather than at the timeout.
  if (event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN") and state.running and state.phase == "request" then
    Scan.Abort(NoReplyReason())
  end
end)

-- Runs fn and aborts the scan with a clear message if it throws, so an error
-- in a later step can never leave the scan marked as running.
local function Guard(step, fn)
  return function(...)
    if not state.running then return end
    local ok, err = pcall(fn, ...)
    if not ok then Scan.Abort(("Scan failed while %s: %s"):format(step, tostring(err))) end
  end
end

function Scan.Start(force)
  local ok, why = Scan.CanStart(force)
  if not ok then ns.Print(why); return false end
  state.running = true
  state.phase = "request"
  state.startedAt = GetTime()
  state.progressAt = GetTime()
  state.requestedAt = time()
  state.diag = {}
  state.busyAtStart = C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() or nil
  WatchDiagnostics(true)
  pcall(frame.RegisterEvent, frame, "REPLICATE_ITEM_LIST_UPDATE")
  Scan.Status("Requesting auction data...")
  ns.Print("Starting full scan...")
  local called, err = pcall(C_AuctionHouse.ReplicateItems)
  if not called then
    Scan.Abort("The game rejected the scan request: " .. tostring(err))
    return false
  end
  local started = state.startedAt
  C_Timer.After(REQUEST_TIMEOUT, function()
    if state.running and state.phase == "request" and state.startedAt == started then
      Scan.Abort(NoReplyReason())
    end
  end)
  return true
end

-- Ends a scan and keeps the reason, with the events seen, for /gh scan why.
function Scan.Abort(reason)
  local phase = state.phase
  state.running = false
  state.phase = nil
  frame:UnregisterEvent("REPLICATE_ITEM_LIST_UPDATE")
  WatchDiagnostics(false)
  if ns.realm then
    ns.realm.lastScanError = { t = time(), reason = reason, phase = phase, busy = state.busyAtStart, events = state.diag }
  end
  state.diag = nil
  Scan.Status(reason)
  ns.Print(reason)
  if state.wiped then
    state.wiped = nil
    Scan.Load() -- bring the previous scan's listings back
  end
  ns.Fire("SCAN_FAILED", reason)
end

-------------------------------------------------------------------------------
-- Auto-scan. While the auction house stays open, a new full scan starts each
-- time the cooldown runs out, so price history builds up while you stand there.
-- After a failed scan it waits a few minutes before trying again.
-------------------------------------------------------------------------------
local AUTO_RETRY = 180
local autoTicker

local AUTO_TELL_AFTER = 30 -- seconds a wait lasts before the status line explains it
local AUTO_BUSY_LIMIT = 60 -- after this long "busy", try anyway: the full scan may not queue behind it

-- Why auto-scan is holding back right now, or nil when it can start. The
-- cooldown is not reported; the Scan button already counts it down.
local function AutoWaitReason()
  if state.running then
    if GetTime() - (state.progressAt or state.startedAt or 0) > STUCK_AFTER then return nil end -- Start resets it
    return false
  end
  if ns.Refresh and ns.Refresh.IsRunning() then return "the craft refresh is still running (/gh refresh stop ends it)" end
  if ns.Buy and ns.Buy.IsBusy() then return "a purchase is still in progress" end
  if Scan.CooldownRemaining() > 0 then return false end
  if state.autoFailedAt and GetTime() - state.autoFailedAt < AUTO_RETRY then
    local err = ns.realm.lastScanError
    return ("retrying in %ds after the last failure%s"):format(math.floor(AUTO_RETRY - (GetTime() - state.autoFailedAt)), err and (": " .. err.reason) or "")
  end
  if C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then
    if state.autoWaiting == "busy" and GetTime() - state.autoWaitSince > AUTO_BUSY_LIMIT then return nil end
    return "busy"
  end
  return nil
end

local function AutoTick()
  if not (ns.settings and ns.settings.autoScan and ns.ahOpen and ns.realm) then state.autoWaiting = nil return end
  local why = AutoWaitReason()
  if why == false then state.autoWaiting = nil return end
  if why then
    if why ~= state.autoWaiting then state.autoWaiting, state.autoWaitSince, state.autoTold = why, GetTime(), nil end
    if not state.autoTold and GetTime() - state.autoWaitSince >= AUTO_TELL_AFTER then
      state.autoTold = true
      Scan.Status("Auto-scan waiting: " .. (why == "busy" and "the auction house is busy answering other requests" or why))
    end
    return
  end
  state.autoWaiting = nil
  ns.Debug("auto-scan starting")
  Scan.Start(false)
end

-- Prints the last failed scan: when, the step it was on, the reason, and the
-- auction house and error events seen while the request was out.
function Scan.Explain()
  local err = ns.realm and ns.realm.lastScanError
  if state.running then
    ns.Print("A scan is running (%s), last progress %ds ago.", state.phase or "?", math.floor(GetTime() - (state.progressAt or state.startedAt or GetTime())))
  end
  if state.autoWaiting then
    ns.Print("Auto-scan is waiting: %s.", state.autoWaiting == "busy" and "the auction house is busy answering other requests" or state.autoWaiting)
  end
  if not err then
    ns.Print("No failed scan recorded since the last successful one (last scan: %s).", ns.realm and ns.realm.lastScan and date("%d %b %H:%M", ns.realm.lastScan) or "never")
    return
  end
  ns.Print("Last failed scan: %s, while %s.", date("%d %b %H:%M", err.t), err.phase or "starting")
  ns.Print("  %s", err.reason or "?")
  if err.busy then ns.Print("  The auction house was already busy with other requests when the scan was asked for.") end
  if err.events and #err.events > 0 then
    ns.Print("  Events while waiting for the server:")
    for _, e in ipairs(err.events) do
      ns.Print("    +%.1fs %s %s", e.after or 0, e.event, table.concat(e.args or {}, ", "))
    end
  elseif err.phase == "request" then
    ns.Print("  No auction house or error events at all while waiting for the server.")
  end
end

function Scan.AutoEnabled()
  return ns.settings and ns.settings.autoScan or false
end

function Scan.SetAuto(on)
  on = on and true or false
  ns.settings.autoScan = on
  if on then
    if not autoTicker then autoTicker = C_Timer.NewTicker(5, AutoTick) end
    ns.Print("Auto-scan on: a full scan starts whenever the cooldown ends while the auction house is open.")
  else
    if autoTicker then autoTicker:Cancel(); autoTicker = nil end
    ns.Print("Auto-scan off.")
  end
  ns.Fire("AUTOSCAN_CHANGED", on)
end

ns.On("READY", function()
  if ns.settings.autoScan and not autoTicker then autoTicker = C_Timer.NewTicker(5, AutoTick) end
end)
ns.On("SCAN_FAILED", function() state.autoFailedAt = GetTime() end)
ns.On("SCAN_COMPLETE", function() state.autoFailedAt = nil end)

-- True when the replicated list reports commodity buyouts per unit rather than
-- per stack. Detected by comparing one scan listing with a live search (see
-- Calibrate) unless /gh units overrides it.
function Scan.PerUnitBuyout()
  local mode = ns.settings.buyoutMode or "auto"
  if mode == "unit" then return true end
  if mode == "stack" then return false end
  return ns.realm and ns.realm.perUnitBuyout or false
end

-- Reads one replicated auction. Returns true when stored, false when unusable,
-- nil when the item data is not cached yet (caller retries). The buyout is
-- taken as the stack total here; StorePrices corrects commodities when the
-- server reports them per unit.
local function Ingest(i)
  local info = { C_AuctionHouse.GetReplicateItemInfo(i) }
  local itemID = info[17]
  if not itemID or itemID == 0 then return false end
  if not info[18] then
    C_Item.RequestLoadItemDataByID(itemID)
    return nil
  end
  local count = info[3] or 1
  if count <= 0 then count = 1 end
  local buyout = info[10] or 0
  local link = C_AuctionHouse.GetReplicateItemLink(i)
  local suffix = ns.SuffixFromLink(link)
  local key = ns.KeyFor(itemID, suffix)
  local listing = {
    key = key, itemID = itemID, suffix = suffix, link = link, name = info[1], icon = info[2],
    count = count, buyout = buyout, unit = buyout / count, minBid = info[8] or 0,
    minIncrement = info[9] or 0, bidAmount = info[11] or 0, owner = info[14],
    timeLeft = C_AuctionHouse.GetReplicateItemTimeLeft(i) or 0, quality = info[4],
  }
  local agg = state.byKey[key]
  if not agg then
    agg = { listings = {}, qty = 0, n = 0, itemID = itemID, name = info[1] }
    state.byKey[key] = agg
  end
  table.insert(agg.listings, listing)
  if buyout > 0 then agg.qty = agg.qty + count; agg.n = agg.n + 1 end
  if info[1] and not state.byName[info[1]] then state.byName[info[1]] = itemID end
  return true
end

local function Signature(l)
  -- %.0f rather than %d: the client's Lua rejects %d for values above 2^31,
  -- and troll listings at millions of gold exceed that in copper.
  return ("%.0f:%.0f:%d"):format(l.count or 0, math.floor(l.buyout or 0), l.timeLeft or 0)
end

-- Runs fn over a list in slices so the client never freezes, then calls done().
-- Each slice stops after `size` items or once it has used SLICE_MS, whichever
-- comes first, so a run of items with thousands of listings each cannot
-- stall a frame.
local SLICE_MS = 12
local Clock = debugprofilestop or function() return os.clock() * 1000 end

local function Batched(list, size, fn, status, done)
  local i, n = 1, #list
  local function step()
    if not state.running then return end
    local limit = math.min(i + size - 1, n)
    local stop = i - 1
    local ok, err = pcall(function()
      local deadline = Clock() + SLICE_MS
      for j = i, limit do
        fn(list[j])
        stop = j
        if Clock() > deadline then break end
      end
    end)
    if not ok then
      Scan.Abort("Scan failed while " .. status .. ": " .. tostring(err))
      return
    end
    i = stop + 1
    Scan.Status(("%s (%d / %d)"):format(status, math.min(i - 1, n), n))
    if i <= n then C_Timer.After(0, step) else Guard("finishing " .. status:lower(), done)() end
  end
  step()
end

local function KeyList()
  local keys = {}
  for key in pairs(state.byKey) do table.insert(keys, key) end
  return keys
end

-- Step 0: find out whether commodity buyouts in the replicated list are per
-- unit or per stack, by searching one commodity whose listings make the two
-- interpretations differ and comparing the cheapest unit price. Runs once an
-- hour at most and only in automatic mode.
local calibrateFrame = CreateFrame("Frame")
local calibratedAt = nil
local SORT_PRICE = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }

local function Calibrate(done)
  if (ns.settings.buyoutMode or "auto") ~= "auto" or not ns.ahOpen or not state.running
     or (calibratedAt and GetTime() - calibratedAt < 3600) then
    done()
    return
  end
  local candidates = {}
  for _, agg in pairs(state.byKey) do
    if agg.n >= 3 and ns.IsCommodity(agg.itemID) then
      local minTotal, minUnit = math.huge, math.huge
      for _, l in ipairs(agg.listings) do
        if l.buyout > 0 then
          if l.buyout < minTotal then minTotal = l.buyout end
          local u = l.buyout / l.count
          if u < minUnit then minUnit = u end
        end
      end
      if minTotal < math.huge and minTotal > minUnit * 1.5 then
        table.insert(candidates, { itemID = agg.itemID, unit = minTotal, stack = minUnit, n = agg.n })
      end
    end
  end
  if #candidates == 0 then done() return end
  table.sort(candidates, function(a, b) return a.n > b.n end)
  Scan.Status("Checking how the server reports commodity prices...")
  local index, finished = 0, false
  local function Conclude(perUnit)
    if finished then return end
    finished = true
    calibrateFrame:UnregisterEvent("COMMODITY_SEARCH_RESULTS_UPDATED")
    calibrateFrame:SetScript("OnEvent", nil)
    calibratedAt = GetTime()
    if perUnit ~= nil and ns.realm then
      local before = ns.realm.perUnitBuyout
      ns.realm.perUnitBuyout = perUnit
      -- A change of interpretation makes earlier commodity history and the
      -- sale-rate snapshot meaningless; the per-stack reading was the default.
      if before ~= perUnit and not (before == nil and perUnit == false) then
        for key, e in pairs(ns.realm.prices) do
          if ns.IsCommodity(ns.ItemIDFromKey(key)) then e.h = nil end
        end
        ns.realm.snapshot = nil
        ns.Print("The full scan reports commodity prices per %s. Prices are now read that way and earlier commodity history was cleared.", perUnit and "unit" or "stack")
      end
      ns.Debug("buyout calibration:", perUnit and "per unit" or "per stack")
    end
    done()
  end
  local TryNext
  TryNext = function()
    if finished then return end
    index = index + 1
    local cand = candidates[index]
    if not cand or index > 3 then Conclude(nil) return end
    local key = C_AuctionHouse.MakeItemKey(cand.itemID)
    local myIndex, waited = index, 0
    calibrateFrame:SetScript("OnEvent", function(_, _, itemID)
      if finished or itemID ~= cand.itemID then return end
      local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, 1)
      local u = r and r.unitPrice
      if not u then TryNext() return end
      local matchUnit = math.abs(u - cand.unit) <= math.max(1, cand.unit * 0.001)
      local matchStack = math.abs(u - cand.stack) <= math.max(1, cand.stack * 0.001)
      if matchUnit and not matchStack then Conclude(true)
      elseif matchStack and not matchUnit then Conclude(false)
      else TryNext() end
    end)
    local function Send()
      if finished or not state.running then Conclude(nil) return end
      if not C_AuctionHouse.IsThrottledMessageSystemReady() then
        waited = waited + 1
        if waited > 25 then Conclude(nil) return end
        C_Timer.After(0.2, Send)
        return
      end
      local ok = pcall(C_AuctionHouse.SendSearchQuery, key, SORT_PRICE, false)
      if not ok then Conclude(nil) return end
      C_Timer.After(5, function() if not finished and index == myIndex then TryNext() end end)
    end
    Send()
  end
  pcall(calibrateFrame.RegisterEvent, calibrateFrame, "COMMODITY_SEARCH_RESULTS_UPDATED")
  TryNext()
end

-- Step 1: sort listings and store the cheapest price and history per item.
local function StorePrices(done)
  local now = state.scanTime
  local prices = ns.realm.prices
  local perUnit = Scan.PerUnitBuyout()
  state.items = 0
  Batched(KeyList(), 400, function(key)
    local agg = state.byKey[key]
    agg.t = now
    if perUnit and ns.IsCommodity(agg.itemID) then
      for _, l in ipairs(agg.listings) do
        l.unit = l.buyout
        l.buyout = l.unit * l.count
      end
    end
    table.sort(agg.listings, function(a, b)
      if a.buyout > 0 and b.buyout > 0 then return a.unit < b.unit end
      return a.buyout > 0 and b.buyout == 0
    end)
    agg.ref = nil -- a floor cached before sorting or the unit fix is wrong
    if agg.n > 0 then
      local s = ns.Pricing.ListingStats(agg.listings)
      local e = prices[key] or {}
      e.m, e.f, e.q, e.n, e.t = s.m, s.f, agg.qty, agg.n, now
      ns.Pricing.RecordHistory(e, s, now)
      prices[key] = e
      state.items = state.items + 1
    end
  end, "Storing prices", done)
end

-- Step 2: compare the previous scan's listings with this one. A listing that
-- vanished before its time-left band could have expired is a sale candidate,
-- but not every disappearance is a sale:
--  * A listing that only moved down a time-left band (Long to Medium) has a
--    new signature but is still there, so unmatched old listings are paired
--    with a same-price listing in a lower band before anything is counted.
--  * Bid-only auctions cannot be bought before they end, so one that vanished
--    early was cancelled.
--  * Buyers take the cheapest listing first. A listing that vanished while a
--    cheaper one from the previous scan is still up was almost certainly
--    cancelled (usually to undercut), not bought. Commodities are bought
--    strictly cheapest first; equipment gets some slack, since a buyer may
--    prefer one listing over another.
-- Each scan with sales also records the dearest unit price that sold, which
-- is what Pricing.ProvenPrice uses as the price buyers actually pay.
local GEAR_SLACK = 1.10

local function InferSales(done)
  local now = state.scanTime
  local snap = ns.realm.snapshot
  local sales = ns.realm.sales
  if not (snap and snap.t and snap.keys) then done() return end
  local elapsed = now - snap.t
  if elapsed <= 0 or elapsed >= 3 * 86400 then done() return end
  local bandMin = {}
  for band = 0, 3 do bandMin[band] = ns.BandMinSeconds(band) end
  local keys = {}
  for key in pairs(snap.keys) do table.insert(keys, key) end
  Batched(keys, 300, function(key)
    local packed = snap.keys[key]
    -- Current listings by "count:buyout", then by band.
    local current = {}
    local agg = state.byKey[key]
    if agg then
      for _, l in ipairs(agg.listings) do
        local cb = ("%.0f:%.0f"):format(l.count or 0, math.floor(l.buyout or 0))
        local bands = current[cb]
        if not bands then bands = {}; current[cb] = bands end
        local band = l.timeLeft or 0
        bands[band] = (bands[band] or 0) + 1
      end
    end
    -- The previous listings, as parallel arrays: "count:buyout", band, kept.
    -- A vanished listing only counts as sold when it could not have expired
    -- in the time between scans, so time is only "observed" for listings
    -- where that holds: listingHours adds it up per listing (a rate per
    -- listing), wallHours is the real time over which sales could be seen.
    local ocb, oband, okept, n, listingHours, wallHours = {}, {}, {}, 0, 0, 0
    for cs, bs, bandText in packed:gmatch("(%d+):(%d+):(%d+)") do
      local band = tonumber(bandText)
      n = n + 1
      ocb[n], oband[n] = cs .. ":" .. bs, band
      if elapsed < (bandMin[band] or 0) then
        listingHours = listingHours + elapsed / 3600
        wallHours = elapsed / 3600
      end
    end
    -- Exact matches first, then listings that aged into a lower band.
    for i = 1, n do
      local bands = current[ocb[i]]
      local band = oband[i]
      if bands and (bands[band] or 0) > 0 then bands[band] = bands[band] - 1; okept[i] = true end
    end
    for i = 1, n do
      if not okept[i] then
        local bands = current[ocb[i]]
        if bands then
          for b = oband[i] - 1, 0, -1 do
            if (bands[b] or 0) > 0 then bands[b] = bands[b] - 1; okept[i] = true; break end
          end
        end
      end
    end
    -- The cheapest listing from last time that is still up. The snapshot is
    -- saved sorted by unit price (buyouts first), so it is the first one kept.
    local survivor
    for i = 1, n do
      if okept[i] then
        local count, buyout = ocb[i]:match("^(%d+):(%d+)$")
        count, buyout = tonumber(count), tonumber(buyout)
        if buyout > 0 and count > 0 then survivor = buyout / count end
        break
      end
    end
    local ceiling = survivor and survivor * (ns.IsCommodityKey(key) and 1.001 or GEAR_SLACK)
    local soldUnits, dearest = 0, nil
    for i = 1, n do
      if not okept[i] and elapsed < (bandMin[oband[i]] or 0) then
        local count, buyout = ocb[i]:match("^(%d+):(%d+)$")
        count, buyout = tonumber(count), tonumber(buyout)
        if buyout > 0 and count > 0 then
          local unit = buyout / count
          if not ceiling or unit <= ceiling then
            soldUnits = soldUnits + count
            if not dearest or unit > dearest then dearest = unit end
          end
        end
      end
    end
    if wallHours > 0 then
      local s = sales[key] or { u = 0, hrs = 0, w = 0 }
      -- Records from before wall time was kept: hrs counted every listing's
      -- hours, so estimate the real hours from the number of listings.
      if not s.w then s.w = (s.hrs or 0) / math.max(1, n) end
      s.u = (s.u or 0) + soldUnits
      s.hrs = (s.hrs or 0) + listingHours
      s.w = s.w + wallHours
      s.t = now
      if s.w > 24 * 14 then -- decay so the rate tracks the last two weeks of the market
        local f = (24 * 14) / s.w
        s.u, s.hrs, s.w = s.u * f, s.hrs * f, s.w * f
      end
      if dearest then ns.Pricing.RecordSalePrice(s, dearest, soldUnits, now) end
      sales[key] = s
    end
  end, "Inferring sales", done)
end

-- Step 3: remember this scan's listings for the next comparison.
local function SaveSnapshot(done)
  local keys = {}
  Batched(KeyList(), 400, function(key)
    local parts = {}
    for _, l in ipairs(state.byKey[key].listings) do table.insert(parts, Signature(l)) end
    keys[key] = table.concat(parts, ";")
  end, "Saving snapshot", function()
    ns.realm.snapshot = { t = state.scanTime, keys = keys }
    done()
  end)
end

-------------------------------------------------------------------------------
-- Saved listings. The last scan's listings, with any refreshes since, are kept
-- in the saved variables so opportunities survive a reload or relog. Each key
-- stores one string of "count:buyout:timeLeft:minBid:bidAmount:owner" records.
-------------------------------------------------------------------------------
local function Encode(agg)
  local parts = {}
  for _, l in ipairs(agg.listings) do
    table.insert(parts, ("%d:%.0f:%d:%.0f:%.0f:%s"):format(l.count or 1, l.buyout or 0, l.timeLeft or 0, l.minBid or 0, l.bidAmount or 0, l.owner or ""))
  end
  local first = agg.listings[1]
  return {
    i = agg.itemID, s = first and first.suffix or 0, n = agg.name, k = first and first.link or nil,
    t = agg.t, r = agg.refreshed and true or nil, L = table.concat(parts, ";"),
  }
end

local function Decode(key, rec)
  local itemID = rec.i
  -- Only ask the item cache when the record lacks a link or name: at login that
  -- would otherwise request thousands of items at once. Icons load lazily.
  local info = (not rec.k or not rec.n) and ns.ItemInfo(itemID) or nil
  local link = rec.k or (info and info.link)
  local name = rec.n or (info and info.name)
  local icon = info and info.icon
  local agg = { listings = {}, qty = 0, n = 0, itemID = itemID, name = name, t = rec.t, refreshed = rec.r and rec.t or nil }
  for part in (rec.L or ""):gmatch("[^;]+") do
    local count, buyout, timeLeft, minBid, bidAmount, owner = part:match("^(%d+):(%d+):(%d+):(%d+):(%d+):(.*)$")
    count = tonumber(count)
    if count and count > 0 then
      buyout, minBid = tonumber(buyout) or 0, tonumber(minBid) or 0
      table.insert(agg.listings, {
        key = key, itemID = itemID, suffix = rec.s or 0, link = link, name = name, icon = icon,
        count = count, buyout = buyout, unit = buyout / count, minBid = minBid,
        minIncrement = math.max(1, math.floor(minBid * 0.05)), bidAmount = tonumber(bidAmount) or 0,
        owner = owner ~= "" and owner or nil, timeLeft = tonumber(timeLeft) or 0, quality = info and info.quality,
        refreshed = rec.r or nil,
      })
      if buyout > 0 then agg.qty = agg.qty + count; agg.n = agg.n + 1 end
    end
  end
  return agg
end

-- Saves (or drops) the listings of one key after a refresh or a purchase.
function Scan.SaveKey(key)
  if not ns.realm or state.running then return end
  local store = ns.realm.listings
  if not store then
    store = { keys = {} }
    ns.realm.listings = store
  end
  store.keys = store.keys or {}
  local agg = state.byKey[key]
  if agg and #agg.listings > 0 then store.keys[key] = Encode(agg) else store.keys[key] = nil end
end

local function SaveListings(done)
  local keys = {}
  Batched(KeyList(), 400, function(key)
    local agg = state.byKey[key]
    if #agg.listings > 0 then keys[key] = Encode(agg) end
  end, "Saving listings", function()
    ns.realm.listings = { t = state.scanTime, keys = keys }
    done()
  end)
end

-- Rebuilds the in-memory listings from the saved copy: at login, and after an
-- aborted scan has thrown the previous scan away.
function Scan.Load()
  local store = ns.realm and ns.realm.listings
  if state.running or not (store and store.keys) then return 0 end
  state.byKey, state.byName = {}, {}
  local listings, items = 0, 0
  for key, rec in pairs(store.keys) do
    if rec.i then
      local agg = Decode(key, rec)
      if #agg.listings > 0 then
        state.byKey[key] = agg
        if agg.name and not state.byName[agg.name] then state.byName[agg.name] = agg.itemID end
        listings, items = listings + #agg.listings, items + 1
      end
    end
  end
  state.total, state.items = listings, items
  if items > 0 then ns.Analysis.Invalidate() end
  return items
end

ns.On("READY", function()
  local items = Scan.Load()
  if items > 0 then ns.Debug("loaded saved listings for", items, "items") end
end)

local function Prune()
  local cutoff = state.scanTime - (ns.settings.pruneDays or 30) * 86400
  local prices = ns.realm.prices
  for key, e in pairs(prices) do
    if (e.t or 0) < cutoff then prices[key] = nil; ns.realm.sales[key] = nil end
  end
end

local function Finish()
  state.scanTime = time()
  state.phase = "finish"
  Calibrate(Guard("checking price units", function()
    StorePrices(function()
      InferSales(function()
        SaveSnapshot(function()
          SaveListings(function()
            local ok, err = pcall(Prune)
            if not ok then ns.Debug("prune failed", err) end
            ns.realm.lastScan = state.scanTime
            state.running = false
            state.phase = nil
            state.wiped = nil
            local seconds = math.floor(GetTime() - state.startedAt)
            Scan.Status(("Scan done: %d auctions, %d items in %ds"):format(state.total, state.items or 0, seconds))
            ns.Print("Scan complete: %d auctions across %d items in %d seconds.", state.total, state.items or 0, seconds)
            if ns.settings.scanSound then pcall(PlaySound, SOUNDKIT and SOUNDKIT.ALARM_CLOCK_WARNING_2 or 12867, "Master") end
            WatchDiagnostics(false)
            state.diag = nil
            if ns.realm then ns.realm.lastScanError = nil end
            ns.Fire("SCAN_COMPLETE")
          end)
        end)
      end)
    end)
  end))
end

local function Retry(attempt)
  if not state.running then return end
  if #state.pending == 0 or attempt > 5 then
    if #state.pending > 0 then ns.Debug("Skipped auctions without item data:", #state.pending) end
    Guard("finishing the scan", Finish)()
    return
  end
  Scan.Status(("Waiting for item data (%d left)..."):format(#state.pending))
  C_Timer.After(1.0, Guard("waiting for item data", function()
    local still = {}
    for _, i in ipairs(state.pending) do
      if Ingest(i) == nil then table.insert(still, i) end
    end
    state.pending = still
    Retry(attempt + 1)
  end))
end

local function Process(n)
  state.phase = "process"
  state.total = n
  state.index = 0
  state.pending = {}
  state.byKey = {}
  state.byName = {}
  state.wiped = true -- the previous listings are gone until this scan finishes
  local function step()
    if not state.running then return end
    local stop = math.min(state.index + BATCH, n)
    local ok, err = pcall(function()
      for i = state.index, stop - 1 do
        if Ingest(i) == nil then table.insert(state.pending, i) end
      end
    end)
    if not ok then
      Scan.Abort("Scan failed while reading auctions: " .. tostring(err))
      return
    end
    state.index = stop
    Scan.Status(("Processing %d / %d"):format(stop, n))
    if stop < n then
      C_Timer.After(0, step)
    else
      Retry(1)
    end
  end
  step()
end

frame:SetScript("OnEvent", function(_, event)
  if event ~= "REPLICATE_ITEM_LIST_UPDATE" or not state.running then return end
  frame:UnregisterEvent("REPLICATE_ITEM_LIST_UPDATE")
  local n = C_AuctionHouse.GetNumReplicateItems() or 0
  if n == 0 then
    Scan.Abort(("The server answered the scan request with an empty auction list after %ds. That is how it refuses a full scan inside its limit of about one per 15 minutes per account, shared with your other characters and other scanning addons. GoldHound's last scan on this realm finished %s."):format(
      math.floor(GetTime() - (state.startedAt or GetTime())), Ago(ns.realm and ns.realm.lastScan)))
    return
  end
  state.phase = "process"
  WatchDiagnostics(false)
  local ok, err = pcall(Process, n)
  if not ok then Scan.Abort("Scan failed while reading auctions: " .. tostring(err)) end
end)

-- Removes a listing you just bought so it stops showing as an opportunity.
ns.On("LISTING_BOUGHT", function(listing, quantity)
  local agg = listing and state.byKey[listing.key]
  if not agg then return end
  for i, l in ipairs(agg.listings) do
    if l == listing then
      if quantity and quantity < l.count then
        l.count = l.count - quantity
        l.buyout = l.unit * l.count
        agg.qty = agg.qty - quantity
      else
        table.remove(agg.listings, i)
        agg.qty = agg.qty - l.count
        agg.n = agg.n - 1
      end
      break
    end
  end
  agg.ref = nil -- the cached floor and totals no longer match the listings
  Scan.SaveKey(listing.key)
  ns.Analysis.Invalidate()
end)
