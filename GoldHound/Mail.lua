-- GoldHound: the sales ledger. A sale is recorded as soon as it is seen, not
-- only when its gold is taken from the mailbox, and moves through three states:
--   "sold"      the auction sold; the gold is on its way (the auction house
--               mails it about an hour later). Seen from the "A buyer has been
--               found" message anywhere, or from your auctions list at the AH.
--   "mail"      the invoice is in the character's mailbox, gold not yet taken.
--   "collected" the gold was taken.
-- Amounts seen before the invoice are estimates (marked est) and are replaced
-- by the invoice's exact figures when it arrives. Entries from before this
-- existed have no state and count as collected.
local ADDON, ns = ...
local Mail = {}
ns.Mail = Mail

local MAX_RECENT = 400
local AH_DELAY = 3600          -- seconds from sale to the gold arriving by mail
local MATCH_SLACK = 300        -- seconds of slack when recognising the same mail again

local function Ledger() return ns.realm and ns.realm.ledger end

-------------------------------------------------------------------------------
-- Entries and the running totals (per item and per day) kept alongside them.
-------------------------------------------------------------------------------
local function Totals(e, sign)
  local ledger = Ledger()
  if e.item then
    local l = ledger.items[e.item] or { n = 0, units = 0, gross = 0, net = 0, first = e.t }
    l.n = l.n + sign
    l.units = l.units + sign * (e.units or 1)
    l.gross = l.gross + sign * (e.gross or 0)
    l.net = l.net + sign * (e.net or 0)
    if sign > 0 then
      l.last = math.max(l.last or 0, e.t)
      l.first = math.min(l.first or e.t, e.t)
      l.name = e.name
    end
    ledger.items[e.item] = l
  end
  local day = date("%Y%m%d", e.t)
  local d = ledger.days[day] or { net = 0, n = 0 }
  d.net = d.net + sign * (e.net or 0)
  d.n = d.n + sign
  ledger.days[day] = d
end

local function Changed()
  ns.Fire("LEDGER_UPDATED")
end

local function Add(e)
  local recent = Ledger().recent
  table.insert(recent, 1, e)
  Totals(e, 1)
  -- Trim the oldest collected entries; pending ones stay until resolved.
  local i = #recent
  while #recent > MAX_RECENT and i > 0 do
    local old = recent[i]
    if not old.state or old.state == "collected" then table.remove(recent, i) end
    i = i - 1
  end
  return e
end

-- Changes an entry's fields, keeping the totals right. A field set to false
-- is cleared.
local function Update(e, fields)
  Totals(e, -1)
  for k, v in pairs(fields) do
    if v == false then e[k] = nil else e[k] = v end
  end
  Totals(e, 1)
end

local function Pending(e) return e.state == "sold" or e.state == "mail" end

local function NameFromLink(link)
  return type(link) == "string" and link:match("%[(.-)%]") or nil
end

-- Estimated net of a sale before the invoice: price less the auction house cut.
local function EstimateNet(gross)
  if not gross then return nil end
  return math.floor(gross * (1 - (ns.settings.ahCut or 0.05)) + 0.5)
end

-------------------------------------------------------------------------------
-- 1. Sold: from your owned auctions at the auction house. Sold auctions there
-- carry the exact price and the time until the gold is mailed. Active ones
-- are remembered so a sale announced away from the AH can be priced.
-------------------------------------------------------------------------------
local SOLD = Enum and Enum.AuctionStatus and Enum.AuctionStatus.Sold or 1

-- The price of the whole auction. buyoutAmount is already the price of the
-- whole stack, commodities included.
local function AuctionGross(a)
  if a.buyoutAmount and a.buyoutAmount > 0 then return a.buyoutAmount end
  if a.unitPrice and a.unitPrice > 0 then return a.unitPrice * (a.quantity or 1) end
  if a.bidAmount and a.bidAmount > 0 then return a.bidAmount end
  return nil
end

-- Called with the owned-auction list whenever the auction house reports it.
function Mail.NoteOwnedAuctions(list)
  if not ns.realm or not ns.charKey then return end
  local rec = ns.db.chars[ns.charKey]
  local active = {}
  local changed = false
  local now = time()
  for _, a in ipairs(list) do
    local itemID = a.itemKey and a.itemKey.itemID
    local name = NameFromLink(a.itemLink) or (itemID and ns.ItemInfo(itemID) and ns.ItemInfo(itemID).name)
    local gross = AuctionGross(a)
    if a.status == SOLD and a.auctionID and name then
      local known
      for _, e in ipairs(Ledger().recent) do
        if e.auction == a.auctionID and e.char == ns.charName then known = e break end
      end
      local fields = {
        auction = a.auctionID, name = name, item = itemID, units = a.quantity or 1,
        gross = gross, net = EstimateNet(gross), est = true, fromChat = false,
        arrives = now + (a.timeLeftSeconds or AH_DELAY),
      }
      if known then
        if known.state == "sold" and known.est and (known.gross ~= gross or math.abs((known.arrives or 0) - fields.arrives) > 60) then
          Update(known, fields); changed = true
        end
      else
        -- A sale first announced in chat claims the matching estimate.
        local claim
        for i = #Ledger().recent, 1, -1 do
          local e = Ledger().recent[i]
          if e.state == "sold" and e.est and e.char == ns.charName and e.name == name and e.fromChat then claim = e break end
        end
        if claim then
          Update(claim, fields)
        else
          fields.t, fields.char, fields.state, fields.fromChat = now, ns.charName, "sold", nil
          Add(fields)
        end
        changed = true
      end
    elseif a.status ~= SOLD and a.auctionID and name then
      table.insert(active, { id = a.auctionID, name = name, item = itemID, qty = a.quantity or 1, gross = gross })
    end
  end
  if rec then rec.auctions = active end
  if changed then Changed() end
end

-------------------------------------------------------------------------------
-- 2. Sold: "A buyer has been found for your auction of X." arrives anywhere.
-- It names the item only, so the price comes from the matching listing seen
-- at the auction house last time (the cheapest one not already counted).
-------------------------------------------------------------------------------
local soldPattern
local function SoldPattern()
  if soldPattern == nil then
    local fmt = ERR_AUCTION_SOLD_S
    if type(fmt) == "string" then
      -- Swap the %s for a marker, escape the rest, then make the marker a capture.
      local marked = fmt:gsub("%%s", "\001")
      local escaped = marked:gsub("([%%%^%$%(%)%.%[%]%*%+%-%?])", "%%%1")
      soldPattern = "^" .. escaped:gsub("\001", "(.+)") .. "$"
    else
      soldPattern = false
    end
  end
  return soldPattern
end

local function OnSystemMessage(msg)
  local pattern = SoldPattern()
  if not pattern or not ns.realm or type(msg) ~= "string" then return end
  local name = msg:match(pattern)
  if not name then return end
  local rec = ns.db.chars[ns.charKey]
  local claimed = {}
  for _, e in ipairs(Ledger().recent) do
    if e.auction and Pending(e) then claimed[e.auction] = true end
  end
  local best
  for _, a in ipairs(rec and rec.auctions or {}) do
    if a.name == name and not claimed[a.id] and a.gross and (not best or a.gross / a.qty < best.gross / best.qty) then best = a end
  end
  local now = time()
  Add({
    t = now, name = name, item = best and best.item or ns.ItemIDByName(name), units = best and best.qty or nil,
    gross = best and best.gross, net = best and EstimateNet(best.gross), est = true, fromChat = true,
    auction = best and best.id, char = ns.charName, state = "sold", arrives = now + AH_DELAY,
  })
  Changed()
end

-------------------------------------------------------------------------------
-- 3. In the mailbox: seller invoices are read as soon as the inbox loads. A
-- mail is recognised again by its expiry time, which does not change.
-------------------------------------------------------------------------------
local function ReadInvoice(index)
  local ok, invoiceType, itemName, buyer, bid, buyout, deposit, consignment, _, etaHour, etaMin, count = pcall(GetInboxInvoiceInfo, index)
  if not ok or not itemName then return nil end
  if invoiceType ~= "seller" and invoiceType ~= "seller_temp_invoice" then return nil end
  local okh, _, _, _, _, money, _, daysLeft = pcall(GetInboxHeaderInfo, index)
  if not okh then return nil end
  local price = (bid and bid > 0) and bid or (buyout or 0)
  if price <= 0 then return nil end
  local inv = {
    name = itemName, buyer = buyer, gross = price, units = count or 1,
    net = (money and money > 0) and money or (price - (consignment or 0) + (deposit or 0)),
    exp = daysLeft and (time() + daysLeft * 86400) or nil,
    temp = invoiceType == "seller_temp_invoice",
  }
  if inv.temp and etaHour then
    -- "Sale pending" mail: the gold itself follows at the given server time.
    local now = time()
    local okt, sh, sm = pcall(GetGameTime)
    if okt and sh then
      local mins = ((etaHour - sh) * 60 + ((etaMin or 0) - (sm or 0))) % (24 * 60)
      inv.arrives = now + mins * 60
    end
  end
  return inv
end

local function SameMail(e, inv)
  local exp = inv.temp and e.tempExp or e.mailExp
  return exp and inv.exp and math.abs(exp - inv.exp) <= MATCH_SLACK
    and e.char == ns.charName and e.name == inv.name and e.gross == inv.gross
end

-- Finds the ledger entry for an invoice, or claims a pending sale for it, or
-- adds one. Returns the entry.
local function Resolve(inv, collecting)
  local recent = Ledger().recent
  for _, e in ipairs(recent) do
    if SameMail(e, inv) then return e, false end
  end
  -- Oldest pending sale of the same item on this character: an exact price
  -- match first, then any estimate.
  local claim
  for pass = 1, 2 do
    for i = #recent, 1, -1 do
      local e = recent[i]
      -- A sale settled as collected elsewhere may still turn up if its mail was
      -- late; it is the same sale, so it is claimed rather than added twice.
      local open = e.state == "sold" or (e.elsewhere and e.state == "collected")
      if open and e.char == ns.charName and e.name == inv.name and not e.mailExp
        and (pass == 2 and e.est or e.gross == inv.gross) then claim = e break end
    end
    if claim then break end
  end
  local fields = { gross = inv.gross, units = inv.units, buyer = inv.buyer, fromChat = false, elsewhere = false }
  fields.item = ns.ItemIDByName(inv.name) or (claim and claim.item) or false
  if inv.temp then
    -- The price is exact; the gold (and so the net) is still to come.
    fields.tempExp, fields.state, fields.arrives, fields.est = inv.exp, "sold", inv.arrives, true
    fields.net = EstimateNet(inv.gross)
  else
    fields.mailExp, fields.state, fields.net, fields.est = inv.exp, collecting and "collected" or "mail", inv.net, false
    if collecting then fields.collected = time() end
  end
  if claim then
    Update(claim, fields)
    return claim, true
  end
  local e = { t = time(), name = inv.name, char = ns.charName }
  for k, v in pairs(fields) do if v ~= false then e[k] = v end end
  return Add(e), true
end

local mailOpen = false

local function ScanInbox()
  if not mailOpen or not ns.realm or type(GetInboxNumItems) ~= "function" then return end
  local okn, shown, total = pcall(GetInboxNumItems)
  if not okn or not shown then return end
  local changed, seen = false, {}
  for i = 1, shown do
    local inv = ReadInvoice(i)
    if inv then
      local e, isNew = Resolve(inv, false)
      seen[e] = true
      changed = changed or isNew
    end
  end
  -- With the whole inbox in view (an empty one included), settle this
  -- character's pending sales. One that is not in the mailbox although its
  -- gold is due was collected somewhere GoldHound did not see, such as on
  -- another PC: it stays in the ledger once, as collected. A sale whose gold
  -- is not due yet stays pending.
  if total and shown >= total then
    local now = time()
    for i = #Ledger().recent, 1, -1 do
      local e = Ledger().recent[i]
      if e.char == ns.charName and not seen[e] then
        if e.state == "mail" or (e.state == "sold" and (e.arrives or e.t) <= now) then
          Update(e, { state = "collected", collected = now, elsewhere = true }); changed = true
        end
      end
    end
  end
  if changed then Changed() end
end

-------------------------------------------------------------------------------
-- 4. Collected: taking the gold (or auto-looting the mail) marks the entry.
-------------------------------------------------------------------------------
local function OnTake(index)
  if not ns.realm then return end
  local inv = ReadInvoice(index)
  if not inv or inv.temp then return end
  local e = Resolve(inv, true)
  if e.state ~= "collected" then Update(e, { state = "collected", collected = time() }) end
  Changed()
end

local function Hook()
  if Mail.hooked then return end
  Mail.hooked = true
  if type(TakeInboxMoney) == "function" then
    hooksecurefunc("TakeInboxMoney", function(index) OnTake(index) end)
  end
  if type(AutoLootMailItem) == "function" then
    hooksecurefunc("AutoLootMailItem", function(index) OnTake(index) end)
  end
end

ns.On("READY", Hook)
ns.RegisterEvent("CHAT_MSG_SYSTEM", OnSystemMessage)
ns.RegisterEvent("MAIL_SHOW", function() mailOpen = true end)
ns.RegisterEvent("MAIL_CLOSED", function() mailOpen = false end)
ns.RegisterEvent("MAIL_INBOX_UPDATE", function() ns.Debounce("mail-scan", 0.3, ScanInbox) end)

-------------------------------------------------------------------------------
-- Queries
-------------------------------------------------------------------------------
-- Net gold from sales in the last N days, pending ones included.
function Mail.NetForDays(days)
  local total, n = 0, 0
  if not ns.realm then return 0, 0 end
  local cutoff = time() - days * 86400
  for _, e in ipairs(ns.realm.ledger.recent or {}) do
    if e.t >= cutoff then total = total + (e.net or 0); n = n + 1 end
  end
  return total, n
end

-- Gold from sales not collected yet. Returns a summary:
-- { mail = gold in mailboxes, coming = gold on its way, unknown = sales whose
--   amount is not known yet, n = pending sales, est = true if any amount is an
--   estimate, chars = { [name] = { mail, coming, n } }, nextAt = earliest arrival }.
function Mail.Pending()
  local out = { mail = 0, coming = 0, unknown = 0, n = 0, chars = {} }
  if not ns.realm then return out end
  for _, e in ipairs(ns.realm.ledger.recent or {}) do
    if Pending(e) then
      local c = out.chars[e.char or "?"] or { mail = 0, coming = 0, n = 0 }
      out.chars[e.char or "?"] = c
      out.n, c.n = out.n + 1, c.n + 1
      if not e.net then out.unknown = out.unknown + 1 end
      if e.est then out.est = true end
      if e.state == "mail" then
        out.mail, c.mail = out.mail + (e.net or 0), c.mail + (e.net or 0)
      else
        out.coming, c.coming = out.coming + (e.net or 0), c.coming + (e.net or 0)
        if e.arrives and (not out.nextAt or e.arrives < out.nextAt) then out.nextAt = e.arrives end
      end
    end
  end
  return out
end

-- "In mailbox", "Arrives 14:05", "Due now" or "Collected" for a ledger entry.
function Mail.StatusText(e)
  if e.state == "mail" then return "|cff60ff60In mailbox|r" end
  if e.state == "sold" then
    if e.arrives and e.arrives > time() then return "|cffffd100Arrives " .. date("%H:%M", e.arrives) .. "|r" end
    return "|cffffd100Due now|r"
  end
  if e.elsewhere then return "Collected (elsewhere)" end
  return "Collected"
end

-- One line describing pending gold, for footers and /gh pending.
function Mail.PendingText()
  local p = Mail.Pending()
  if p.n == 0 then return "No sale gold pending." end
  local parts = {}
  if p.mail > 0 then table.insert(parts, ns.Money(p.mail) .. " in mailboxes") end
  if p.coming > 0 then
    table.insert(parts, ns.Money(p.coming) .. " on its way" .. (p.nextAt and p.nextAt > time() and (" (next " .. date("%H:%M", p.nextAt) .. ")") or ""))
  end
  if p.unknown > 0 then table.insert(parts, ("%d sale%s of unknown amount"):format(p.unknown, p.unknown == 1 and "" or "s")) end
  return ("Pending sale gold: %s%s, from %d sale%s."):format(p.est and "~" or "", table.concat(parts, ", "), p.n, p.n == 1 and "" or "s")
end
