-- GoldHound: Azeroth Commerce Authority (and Durotar Supply and Logistics).
-- Works out the cheapest way to earn Merchant's Favor: which Waylaid Crate to
-- fill, and with what. Each crate takes one bundle from its list; GoldHound
-- prices every bundle at the cheapest of buying it, a vendor, or crafting it
-- on one of your characters, then divides by the Favor the crate pays.
--
-- The crate list below is shipped data from player guides (November 2026).
-- What the game shows overrides it as you play:
--   * crate item IDs: from crates in your bags or on the auction house;
--   * fill options: read from a crate's tooltip once its item ID is known;
--   * Favor per crate: measured from your own turn-ins (the Performance Bonus
--     can add up to 100%, so the lowest payout seen is the base, and the
--     average is what a crate is expected to pay).
local ADDON, ns = ...
local Commerce = {}
ns.Commerce = Commerce

local TIERS = { "Apprentice", "Journeyman", "Expert", "Artisan" }
local LEVEL = { Apprentice = 10, Journeyman = 10, Expert = 20, Artisan = 35 }
-- Favor per crate from player reports. Crafted goods pay double. The Artisan
-- figures are expected, not confirmed.
local FAVOR = {
  gathered = { Apprentice = 5, Journeyman = 10, Expert = 15, Artisan = 20 },
  crafted = { Apprentice = 10, Journeyman = 20, Expert = 30, Artisan = 40 },
}
local UNCONFIRMED = { Artisan = true }

-- { crate name, tier, kind, { { itemID, quantity, name }, ... } }
local SEED = {
  { "Apprentice Herbs", "Apprentice", "gathered", { { 2447, 20, "Peacebloom" }, { 765, 20, "Silverleaf" }, { 2449, 10, "Earthroot" }, { 785, 10, "Mageroyal" }, { 2450, 10, "Briarthorn" } } },
  { "Journeyman Herbs", "Journeyman", "gathered", { { 3820, 10, "Stranglekelp" }, { 2453, 10, "Bruiseweed" }, { 3355, 10, "Wild Steelbloom" }, { 3369, 10, "Grave Moss" }, { 3356, 10, "Kingsblood" } } },
  { "Earthly Expert Herbs", "Expert", "gathered", { { 3357, 20, "Liferoot" }, { 3818, 10, "Fadeleaf" }, { 3821, 10, "Goldthorn" }, { 3358, 10, "Khadgar's Whisker" } } },
  { "Flowering Expert Herbs", "Expert", "gathered", { { 3819, 10, "Wintersbite" }, { 4625, 10, "Firebloom" }, { 8831, 20, "Purple Lotus" }, { 8836, 10, "Arthas' Tears" } } },
  { "Earthly Artisan Herbs", "Artisan", "gathered", { { 13464, 10, "Golden Sansam" }, { 8838, 20, "Sungrass" }, { 8839, 10, "Blindweed" }, { 8845, 10, "Ghost Mushroom" }, { 8846, 10, "Gromsblood" } } },
  { "Flowering Artisan Herbs", "Artisan", "gathered", { { 13463, 20, "Dreamfoil" }, { 13465, 20, "Mountain Silversage" }, { 13466, 20, "Plaguebloom" }, { 13467, 20, "Icecap" } } },

  { "Apprentice Ore", "Apprentice", "gathered", { { 2770, 20, "Copper Ore" }, { 2771, 20, "Tin Ore" } } },
  { "Journeyman Ore", "Journeyman", "gathered", { { 2775, 10, "Silver Ore" }, { 2772, 20, "Iron Ore" } } },
  { "Expert Ore", "Expert", "gathered", { { 2776, 10, "Gold Ore" }, { 3858, 20, "Mithril Ore" } } },
  { "Artisan Ore", "Artisan", "gathered", { { 7911, 10, "Truesilver Ore" }, { 10620, 20, "Thorium Ore" }, { 11370, 20, "Dark Iron Ore" } } },

  { "Apprentice Textiles", "Apprentice", "gathered", { { 2589, 40, "Linen Cloth" }, { 2318, 20, "Light Leather" } } },
  { "Journeyman Textiles", "Journeyman", "gathered", { { 2592, 20, "Wool Cloth" }, { 4306, 40, "Silk Cloth" }, { 2319, 20, "Medium Leather" } } },
  { "Expert Textiles", "Expert", "gathered", { { 4338, 40, "Mageweave Cloth" }, { 4234, 20, "Heavy Leather" } } },
  { "Artisan Textiles", "Artisan", "gathered", { { 14047, 40, "Runecloth" }, { 4304, 20, "Thick Leather" }, { 8170, 20, "Rugged Leather" } } },

  { "Apprentice Curiosities", "Apprentice", "gathered", { { 10940, 20, "Strange Dust" }, { 10939, 4, "Greater Magic Essence" }, { 10978, 6, "Small Glimmering Shard" }, { 11084, 2, "Large Glimmering Shard" } } },
  { "Journeyman Curiosities", "Journeyman", "gathered", { { 11083, 20, "Soul Dust" }, { 11082, 4, "Greater Astral Essence" }, { 11138, 6, "Small Glowing Shard" }, { 11139, 2, "Large Glowing Shard" } } },
  { "Expert Curiosities", "Expert", "gathered", { { 11137, 20, "Vision Dust" }, { 11135, 4, "Greater Mystic Essence" }, { 11177, 6, "Small Radiant Shard" }, { 11178, 2, "Large Radiant Shard" } } },
  { "Artisan Curiosities", "Artisan", "gathered", { { 11176, 20, "Dream Dust" }, { 11175, 4, "Greater Nether Essence" }, { 14343, 6, "Small Brilliant Shard" }, { 14344, 2, "Large Brilliant Shard" } } },

  { "Apprentice Fabrics", "Apprentice", "crafted", { { 4231, 2, "Cured Light Hide" }, { 2996, 20, "Bolt of Linen Cloth" } } },
  { "Journeyman Fabrics", "Journeyman", "crafted", { { 2997, 6, "Bolt of Woolen Cloth" }, { 4305, 10, "Bolt of Silk Cloth" }, { 4233, 2, "Cured Medium Hide" } } },
  { "Expert Fabrics", "Expert", "crafted", { { 4339, 8, "Bolt of Mageweave" }, { 4236, 2, "Cured Heavy Hide" } } },
  { "Artisan Fabrics", "Artisan", "crafted", { { 14048, 8, "Bolt of Runecloth" }, { 8172, 2, "Cured Thick Hide" } } },

  { "Apprentice Ingots", "Apprentice", "crafted", { { 2840, 20, "Copper Bar" }, { 3576, 20, "Tin Bar" }, { 2841, 10, "Bronze Bar" } } },
  { "Journeyman Ingots", "Journeyman", "crafted", { { 2842, 10, "Silver Bar" }, { 3575, 20, "Iron Bar" } } },
  { "Expert Ingots", "Expert", "crafted", { { 3860, 20, "Mithril Bar" }, { 3859, 15, "Steel Bar" }, { 3577, 10, "Gold Bar" } } },
  { "Artisan Ingots", "Artisan", "crafted", { { 11371, 2, "Dark Iron Bar" }, { 6037, 10, "Truesilver Bar" }, { 12359, 20, "Thorium Bar" } } },

  { "Apprentice Parts", "Apprentice", "crafted", { { 4359, 16, "Handful of Copper Bolts" }, { 4361, 16, "Copper Tube" }, { 4363, 4, "Copper Modulator" } } },
  { "Journeyman Parts", "Journeyman", "crafted", { { 4371, 8, "Bronze Tube" }, { 4375, 7, "Whirring Bronze Gizmo" }, { 4382, 4, "Bronze Framework" }, { 10558, 45, "Gold Power Core" } } },
  { "Expert Parts", "Expert", "crafted", { { 4387, 8, "Iron Strut" }, { 10559, 5, "Mithril Tube" }, { 10560, 12, "Unstable Trigger" }, { 10561, 5, "Mithril Casing" } } },
  { "Artisan Parts", "Artisan", "crafted", { { 15994, 5, "Thorium Widget" }, { 18631, 5, "Truesilver Transformer" }, { 16000, 2, "Thorium Tube" } } },
}

local CRATE_PREFIX = "Waylaid Crate: "
local FAVOR_NAME = "Merchant's Favor"

-- Saved, account-wide: what the game has shown, which overrides the seed.
-- crateIDs[short name] = item ID; fills[short name] = { seen = time, list = { {id, qty, name}, ... } };
-- payouts[short name] = { n, sum, min }; currencyID = Merchant's Favor's ID.
local function DB()
  local db = ns.db.commerce
  if not db then
    db = { crateIDs = {}, fills = {}, payouts = {} }
    ns.db.commerce = db
  end
  return db
end

local crates, byShort = {}, {}
for _, s in ipairs(SEED) do
  local c = { short = s[1], name = CRATE_PREFIX .. s[1], tier = s[2], kind = s[3], seedFills = s[4] }
  table.insert(crates, c)
  byShort[s[1]] = c
end

-- "Waylaid Crate: Artisan Fabrics" or "Sealed Crate: Artisan Fabrics" -> "Artisan Fabrics".
local function ShortName(name)
  return type(name) == "string" and name:match("^[^:]*[Cc]rate:%s*(.+)$") or nil
end

-------------------------------------------------------------------------------
-- What the game shows
-------------------------------------------------------------------------------
-- Crate item IDs from your bags (after any bag change) and the auction house.
local function LearnCrateID(itemID)
  local info = ns.ItemInfo(itemID)
  local short = info and info.name and info.name:find(CRATE_PREFIX, 1, true) == 1 and ShortName(info.name)
  if short and DB().crateIDs[short] ~= itemID then
    DB().crateIDs[short] = itemID
    if not byShort[short] then
      -- A crate the seed does not know: keep it so its tooltip can fill it in.
      local c = { short = short, name = info.name, tier = short:match("^(%a+)") or "?", kind = "gathered", seedFills = {} }
      for _, t in ipairs(TIERS) do if short:find(t, 1, true) then c.tier = t end end
      table.insert(crates, c)
      byShort[short] = c
    end
    return true
  end
end

local function ScanBagsForCrates()
  local rec = ns.db and ns.charKey and ns.db.chars[ns.charKey]
  for itemID in pairs(rec and rec.bags or {}) do LearnCrateID(itemID) end
end

local function CrateID(c)
  local id = DB().crateIDs[c.short]
  if id then return id end
  id = ns.ItemIDByName(c.name)
  if id then DB().crateIDs[c.short] = id end
  return id
end

-- Fill options from a crate's tooltip. The exact wording is not documented,
-- so a line counts only when it names an item GoldHound can identify:
-- "20 Peacebloom", "Peacebloom x20", "Peacebloom (20)".
local function StripColour(s)
  return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local seedNames = {}
for _, s in ipairs(SEED) do
  for _, f in ipairs(s[4]) do seedNames[f[3]] = f[1] end
end

local function ItemByName(name)
  name = name and name:gsub("^%s+", ""):gsub("[%s%.,;]+$", "")
  if not name or name == "" then return nil end
  return seedNames[name] or ns.ItemIDByName(name), name
end

local tooltipRead = {}
local function ReadTooltip(c)
  local id = CrateID(c)
  if not id or tooltipRead[c.short] or not (C_TooltipInfo and C_TooltipInfo.GetItemByID) then return end
  local ok, data = pcall(C_TooltipInfo.GetItemByID, id)
  if not ok or not data or not data.lines then return end
  tooltipRead[c.short] = true
  local fills = {}
  for _, line in ipairs(data.lines) do
    local text = line.leftText and StripColour(line.leftText)
    if text then
      for part in text:gmatch("[^\n]+") do
        local qty, name = part:match("^%s*[%-%*]?%s*(%d+)%s*x?%s+(.+)$")
        if not qty then name, qty = part:match("^%s*[%-%*]?%s*(.-)%s*[xX]%s*(%d+)%s*$") end
        if not qty then name, qty = part:match("^%s*[%-%*]?%s*(.-)%s*%((%d+)%)%s*$") end
        local itemID, clean = ItemByName(name)
        if qty and itemID then table.insert(fills, { itemID, tonumber(qty), clean }) end
      end
    end
  end
  if #fills > 0 then DB().fills[c.short] = { seen = time(), list = fills } end
end

local function Fills(c)
  ReadTooltip(c)
  local seen = DB().fills[c.short]
  if seen and seen.list then return seen.list, true end
  return c.seedFills, false
end

-- Favor per crate: measured from your turn-ins when available.
-- Returns expected Favor, base Favor, and a source tag.
local function Favor(c)
  local seed = FAVOR[c.kind] and FAVOR[c.kind][c.tier]
  local p = DB().payouts[c.short]
  if p and p.n > 0 then
    local base = seed and math.min(p.min, seed) or p.min
    local expected = p.n >= 3 and p.sum / p.n or base
    return expected, base, ("seen %d turn-in%s"):format(p.n, p.n == 1 and "" or "s")
  end
  if seed then return seed, seed, UNCONFIRMED[c.tier] and "expected, not confirmed" or "player reports" end
  return nil, nil, "unknown"
end

-- Turn-ins: the quest window names the sealed crate being handed in; the
-- Favor gained just after is that crate's payout.
local pendingCrate, pendingAt
ns.RegisterEvent("QUEST_COMPLETE", function()
  pendingCrate = nil
  local n = GetNumQuestItems and GetNumQuestItems() or 0
  for i = 1, n do
    local name = GetQuestItemInfo("required", i)
    local short = ShortName(name)
    if short then pendingCrate, pendingAt = short, time() end
  end
end)

-- Merchant's Favor's currency ID, found by name the first time it is needed.
local function FavorID(hint)
  local db = DB()
  if db.currencyID then return db.currencyID end
  if not C_CurrencyInfo then return nil end
  if hint then
    local ok, info = pcall(C_CurrencyInfo.GetCurrencyInfo, hint)
    if ok and info and info.name == FAVOR_NAME then db.currencyID = hint return hint end
  end
  local okn, n = pcall(C_CurrencyInfo.GetCurrencyListSize)
  for i = 1, okn and n or 0 do
    local ok, info = pcall(C_CurrencyInfo.GetCurrencyListInfo, i)
    if ok and info and info.name == FAVOR_NAME then
      local okl, link = pcall(C_CurrencyInfo.GetCurrencyListLink, i)
      local id = okl and type(link) == "string" and tonumber(link:match("currency:(%d+)"))
      if id then db.currencyID = id return id end
    end
  end
  return nil
end

function Commerce.Balance()
  local id = ns.db and FavorID()
  if not id then return nil end
  local ok, info = pcall(C_CurrencyInfo.GetCurrencyInfo, id)
  return ok and info and info.quantity or nil
end

-- The event's arguments differ between clients, so the change is worked out
-- from the balance when the event does not give it.
local lastBalance
ns.RegisterEvent("CURRENCY_DISPLAY_UPDATE", function(currencyID, _, change)
  if not ns.db then return end
  local id = FavorID(currencyID)
  if not id or (currencyID and currencyID ~= id) then return end
  local balance = Commerce.Balance()
  if not balance then return end
  local delta = (currencyID == id and change) or (lastBalance and balance - lastBalance) or nil
  lastBalance = balance
  local rec = ns.db.chars[ns.charKey]
  if rec then rec.favor = balance end
  if pendingCrate and delta and delta > 0 and time() - (pendingAt or 0) <= 10 then
    local p = DB().payouts[pendingCrate] or { n = 0, sum = 0 }
    p.n, p.sum = p.n + 1, p.sum + delta
    p.min = math.min(p.min or delta, delta)
    DB().payouts[pendingCrate] = p
    pendingCrate = nil
  end
  ns.Fire("COMMERCE_UPDATED")
end)
ns.On("READY", function() lastBalance = Commerce.Balance() end)

ns.On("INVENTORY_UPDATED", function() if ns.db then ScanBagsForCrates() end end)
ns.On("SCAN_COMPLETE", function() tooltipRead = {} end)

-------------------------------------------------------------------------------
-- Costs
-------------------------------------------------------------------------------
-- Cheapest way to get `qty` of an item: vendor, auction house or crafting.
-- Returns total copper, source and detail (recipe ID when crafted).
local function BundleCost(itemID, qty)
  local unit, source, detail = ns.Pricing.ReagentCost(itemID, 0, nil, qty)
  if not unit then return nil end
  return unit * qty, source, detail
end

local function SourceText(source, detail)
  if source == "craft" then
    local r = detail and ns.db.recipes[detail]
    local who = r and ns.Chars.WhoKnows(r)
    return "craft" .. (who and (" (" .. who .. ")") or "")
  end
  if source == "ah" then return "auction house" end
  return source or "?"
end

-- One row per crate, with its cheapest fill. `rows[i].options` lists every
-- fill option, cheapest first.
function Commerce.CrateRows()
  local rows = {}
  if not ns.db then return rows end
  for _, c in ipairs(crates) do
    local favor, base, favorSource = Favor(c)
    local fills, fromGame = Fills(c)
    local options = {}
    for _, f in ipairs(fills) do
      local cost, source, detail = BundleCost(f[1], f[2])
      table.insert(options, {
        itemID = f[1], qty = f[2], name = f[3], cost = cost, source = source, detail = detail,
        perFavor = cost and favor and cost / favor or nil, have = ns.Inventory.Count(f[1]),
      })
    end
    table.sort(options, function(a, b)
      if (a.cost ~= nil) ~= (b.cost ~= nil) then return a.cost ~= nil end
      return (a.cost or 0) < (b.cost or 0)
    end)
    local best = options[1]
    local crateID = CrateID(c)
    local crateCost, have
    local crateListed
    if crateID then
      local price, _, got, source = ns.Pricing.AcquireCost(ns.KeyFor(crateID, 0), 1)
      crateCost, crateListed = price, source == "listings" and got and got > 0
      have = ns.Inventory.Count(crateID)
    end
    local fillCost = best and best.cost
    local row = {
      crate = c, name = c.name, short = c.short, tier = c.tier, kind = c.kind, level = LEVEL[c.tier],
      itemID = crateID or (best and best.itemID), favor = favor, baseFavor = base, favorSource = favorSource,
      fillsFromGame = fromGame, options = options, best = best, fillCost = fillCost, crateCost = crateCost,
      have = have or 0, crateListed = crateListed,
      perFavorFill = fillCost and favor and fillCost / favor or nil,
      totalCost = fillCost and crateCost and fillCost + crateCost or nil,
      perFavorBuy = fillCost and crateCost and favor and (fillCost + crateCost) / favor or nil,
    }
    if crateID then
      local info = ns.ItemInfo(crateID)
      row.link, row.icon = info and info.link, info and info.icon
    end
    table.insert(rows, row)
  end
  return rows
end

-- The gold value of one Merchant's Favor: the cheapest way to earn it when
-- buying the crate too. Later parts of the Commerce tab (writs, recipes) price
-- Favor with this. Returns copper per Favor and the row it comes from.
function Commerce.FavorPrice(rows)
  rows = rows or Commerce.CrateRows()
  local best
  for _, r in ipairs(rows) do
    if r.perFavorBuy and (not best or r.perFavorBuy < best.perFavorBuy) then best = r end
  end
  return best and best.perFavorBuy, best
end

function Commerce.FillText(o)
  if not o then return "|cff9d9d9dno price yet|r" end
  return ("%d %s"):format(o.qty, o.name)
end

function Commerce.SourceText(o) return o and SourceText(o.source, o.detail) or "" end

function Commerce.Footer(rows)
  rows = rows or Commerce.CrateRows()
  local parts = {}
  local balance = Commerce.Balance()
  if balance then table.insert(parts, ("You have %d Merchant's Favor."):format(balance)) end
  local price, best = Commerce.FavorPrice(rows)
  if best then
    table.insert(parts, ("Cheapest Favor: %s per Favor, buying %s and filling it with %s (%s)."):format(
      ns.Money(price), best.short, Commerce.FillText(best.best), Commerce.SourceText(best.best)))
  end
  local held
  for _, r in ipairs(rows) do
    if r.have > 0 and r.perFavorFill and (not held or r.perFavorFill < held.perFavorFill) then held = r end
  end
  if held then
    table.insert(parts, ("With crates you hold: %s per Favor (%s)."):format(ns.Money(held.perFavorFill), held.short))
  end
  if #parts == 0 then return "Scan the auction house for crate and material prices." end
  return table.concat(parts, " ")
end

-------------------------------------------------------------------------------
-- Reputation: Craftsman's Writs and Forged Delivery Receipts.
--
-- A sealed writ (Sealed Journeyman's / Expert's / Artisan's Writ) opens into a
-- named order, "Craftsman's Writ: Blue Overalls", which asks for that item.
-- Both kinds trade on the auction house. Each distinct order can be delivered
-- once a day; extra copies keep. A writ pays 75, 125 or 200 reputation and a
-- coin pouch. A Forged Delivery Receipt (15 Favor, needs Friendly) turns an
-- empty Waylaid Crate into 50 reputation, with no daily limit.
--
-- The order list is shipped from player guides (November 2026) and grows as
-- you open writs: a new order is filed under the tier of the sealed writ that
-- produced it, and every opening is counted so a sealed writ's value can be
-- weighted by what writs of its tier actually roll. Quantities come from the
-- quest objectives once a writ's quest is in your log.
-------------------------------------------------------------------------------
local REP = { Journeyman = 75, Expert = 125, Artisan = 200 }
local POUCH = { Journeyman = 3300, Expert = 7000, Artisan = 7500 } -- average coin pouch, copper
local RECEIPT_REP, RECEIPT_FAVOR, RECEIPT_SILVER = 50, 15, 100
local THRESHOLDS = { { 3000, "Friendly" }, { 9000, "Honored" }, { 21000, "Revered" }, { 42000, "Exalted" } }
local FACTIONS = { ["Azeroth Commerce Authority"] = true, ["Durotar Supply and Logistics"] = true }

-- { item, tier, profession, skill, zone, customer[, quantity] }
local ORDERS = {
  { "Elixir of Lesser Agility", "Journeyman", "Alchemy", 165, "Stonetalon Mountains", "Ziz Fizziks" },
  { "Rough Bronze Leggings", "Journeyman", "Blacksmithing", 120, "Stonetalon Mountains", "Ziz Fizziks" },
  { "Shadow Goggles", "Journeyman", "Engineering", 145, "Stonetalon Mountains", "Ziz Fizziks" },
  { "Heavy Quiver", "Journeyman", "Leatherworking", 145, "Stonetalon Mountains", "Ziz Fizziks" },
  { "Red Woolen Boots", "Journeyman", "Tailoring", 80, "Stonetalon Mountains", "Ziz Fizziks" },
  { "Draught of Water Breathing", "Journeyman", "Alchemy", 120, "Wetlands", "Kixxle" },
  { "Green Iron Boots", "Journeyman", "Blacksmithing", 150, "Wetlands", "Kixxle" },
  { "Crafted Solid Shot", "Journeyman", "Engineering", 125, "Wetlands", "Kixxle", 200 },
  { "Red Whelp Gloves", "Journeyman", "Leatherworking", 120, "Wetlands", "Kixxle" },
  { "Spider Silk Slippers", "Journeyman", "Tailoring", 135, "Wetlands", "Kixxle" },
  { "Shadow Protection Potion", "Journeyman", "Alchemy", 160, "Duskwood", "Kzixx" },
  { "Minor Recombobulator", "Journeyman", "Engineering", 165, "Duskwood", "Kzixx" },
  { "Dark Leather Tunic", "Journeyman", "Leatherworking", 100, "Duskwood", "Kzixx" },
  { "Small Silk Pack", "Journeyman", "Tailoring", 145, "Duskwood", "Kzixx" },
  { "Silver Skeleton Key", "Journeyman", "Blacksmithing", 75, "Duskwood", "Battered Trunk" },
  { "Elixir of Defense", "Journeyman", "Alchemy", 215, "Thousand Needles", "Rizzle Brassbolts" },
  { "Big Bronze Knife", "Journeyman", "Blacksmithing", 110, "Thousand Needles", "\"Plucky\" Johnson" },
  { "Big Bronze Bomb", "Journeyman", "Engineering", 140, "Thousand Needles", "Razzeric" },
  { "Barbaric Gloves", "Journeyman", "Leatherworking", 150, "Thousand Needles", "Goblin Pit Boss" },
  { "Greater Adept's Robe", "Journeyman", "Tailoring", 115, "Thousand Needles", "Magus Tirth" },
  { "Elixir of Wisdom", "Journeyman", "Alchemy", 120, "Arathi Highlands", "Muggol Breezebeard" },
  { "Golden Rod", "Journeyman", "Blacksmithing", 130, "Arathi Highlands", "Muggol Breezebeard" },
  { "Explosive Sheep", "Journeyman", "Engineering", 175, "Arathi Highlands", "Alyce" },
  { "Fine Leather Pants", "Journeyman", "Leatherworking", 105, "Arathi Highlands", "Alyce" },
  { "Blue Overalls", "Journeyman", "Tailoring", 100, "Arathi Highlands", "Alyce" },
  { "Lesser Mana Potion", "Journeyman", "Alchemy", 145, "Ashenvale", "Ash'alari" },
  { "Iridescent Hammer", "Journeyman", "Blacksmithing", 145, "Ashenvale", "Cowardly Peon" },
  { "Azure Silk Hood", "Journeyman", "Tailoring", 130, "Ashenvale", "Cowardly Peon" },
  { "Moonsight Rifle", "Journeyman", "Engineering", 170, "Ashenvale", "Grembly" },
  { "Herbalist's Gloves", "Journeyman", "Leatherworking", 135, "Ashenvale", "Murache" },
  { "Lesser Troll's Blood Elixir", "Journeyman", "Alchemy", 150, "Stranglethorn Vale", "Short John Mithril" },
  { "Green Iron Gauntlets", "Journeyman", "Blacksmithing", 155, "Stranglethorn Vale", "\"Sea Wolf\" MacKinley" },
  { "Gnomish Universal Remote", "Journeyman", "Engineering", 150, "Stranglethorn Vale", "Scooty" },
  { "Dark Leather Shoulders", "Journeyman", "Leatherworking", 140, "Stranglethorn Vale", "Narkk" },
  { "Colorful Kilt", "Journeyman", "Tailoring", 95, "Stranglethorn Vale", "Hekshi" },
  { "Pearl-Handled Dagger", "Journeyman", "Blacksmithing", 115, "Alterac Mountains", "Alan Sneeks" },
  { "Ornate Spyglass", "Journeyman", "Engineering", 160, "Alterac Mountains", "Alan Sneeks" },
  { "Lesser Wizard's Robe", "Journeyman", "Tailoring", 130, "Alterac Mountains", "Alan Sneeks" },
  { "Heavy Leather Ball", "Journeyman", "Leatherworking", 125, "Alterac Mountains", "Sos'mol" },
  { "Phoenix Pants", "Journeyman", "Tailoring", 125, "Alterac Mountains", "Bath'rah the Windwatcher" },
  { "Free Action Potion", "Journeyman", "Alchemy", 175, "Hillsbrad Foothills", "Webbed Mudsnout Gnoll" },
  { "Heavy Bronze Mace", "Journeyman", "Blacksmithing", 135, "Hillsbrad Foothills", "Gorgrash" },
  { "Practice Lock", "Journeyman", "Engineering", 115, "Hillsbrad Foothills", "Gorgrash" },
  { "Pilferer's Gloves", "Journeyman", "Leatherworking", 140, "Hillsbrad Foothills", "Kris Legace" },

  { "Lesser Invisibility Potion", "Expert", "Alchemy", 185, "Desolace", "Centaur Pariah" },
  { "Inlaid Mithril Cylinder", "Expert", "Blacksmithing", 200, "Desolace", "Bibbly F'utzbuckle" },
  { "Advanced Target Dummy", "Expert", "Engineering", 185, "Desolace", "Bibbly F'utzbuckle" },
  { "Guardian Cloak", "Expert", "Leatherworking", 180, "Desolace", "Azore Aldamort" },
  { "Shadoweave Gloves", "Expert", "Tailoring", 205, "Desolace", "Willow" },
  { "Lesser Stoneshield Potion", "Expert", "Alchemy", 230, "Dustwallow Marsh", "Mudcrush Durtfeet" },
  { "Steel Weapon Chain", "Expert", "Blacksmithing", 190, "Dustwallow Marsh", "Ugbert" },
  { "Craftsman's Monocle", "Expert", "Engineering", 205, "Dustwallow Marsh", "The Ravenous" },
  { "Dusky Bracers", "Expert", "Leatherworking", 180, "Dustwallow Marsh", "The Ravenous" },
  { "Crimson Silk Robe", "Expert", "Tailoring", 185, "Dustwallow Marsh", "Tabetha" },
  { "Nature Protection Potion", "Expert", "Alchemy", 210, "Felwood", "Greta Mosshoof" },
  { "Ornate Mithril Shoulders", "Expert", "Blacksmithing", 220, "Felwood", "Taronn Redfeather" },
  { "Goblin Land Mine", "Expert", "Engineering", 215, "Felwood", "Jessir Moonbow" },
  { "Wild Leather Helmet", "Expert", "Leatherworking", 220, "Felwood", "Ivy Leafrunner" },
  { "Shadoweave Robe", "Expert", "Tailoring", 195, "Felwood", "Eridan Bluewind" },
  { "Great Rage Potion", "Expert", "Alchemy", 195, "Moonglade", "Dendrite Starblaze" },
  { "Moonsteel Broadsword", "Expert", "Blacksmithing", 180, "Moonglade", "Meliri" },
  { "Unstable Trigger", "Expert", "Engineering", 200, "Moonglade", "Narianna" },
  { "Quickdraw Quiver", "Expert", "Leatherworking", 220, "Moonglade", "Narianna" },
  { "Star Belt", "Expert", "Tailoring", 185, "Moonglade", "Mylentha Riverbend" },
  { "Mana Potion", "Expert", "Alchemy", 180, "Riverglades", "Spek" },
  { "Golden Scale Coif", "Expert", "Blacksmithing", 190, "Riverglades", "Spek" },
  { "Flash Bomb", "Expert", "Engineering", 185, "Riverglades", "Spek" },
  { "Swift Boots", "Expert", "Leatherworking", 195, "Riverglades", "Spek" },
  { "Black Mageweave Vest", "Expert", "Tailoring", 185, "Riverglades", "Spek" },
  { "Fire Protection Potion", "Expert", "Alchemy", 210, "Searing Gorge", "Durganon" },
  { "Solid Sharpening Stone", "Expert", "Blacksmithing", 175, "Searing Gorge", "Master Smith Burninate" },
  { "Fire Goggles", "Expert", "Engineering", 225, "Searing Gorge", "Durganon" },
  { "Nightscape Shoulders", "Expert", "Leatherworking", 205, "Searing Gorge", "Evonice Sootsmoker" },
  { "Red Mageweave Pants", "Expert", "Tailoring", 195, "Searing Gorge", "Lookout Captain Lolo Longstriker" },
  { "Goblin Rocket Fuel", "Expert", "Alchemy", 225, "Tanaris", "Alchemist Pestlezugg" },
  { "Truesilver Rod", "Expert", "Blacksmithing", 180, "Tanaris", "Spigot Operator Luglunket" },
  { "Gyromatic Micro-Adjuster", "Expert", "Engineering", 175, "Tanaris", "Jhordy Lapforge" },
  { "Big Voodoo Robe", "Expert", "Leatherworking", 210, "Tanaris", "Yeh'kinya" },
  { "White Bandit Mask", "Expert", "Tailoring", 185, "Tanaris", "Vizzklick" },
  { "Frost Protection Potion", "Expert", "Alchemy", 205, "Badlands", "Lotwil Veriatus" },
  { "Steel Plate Helm", "Expert", "Blacksmithing", 210, "Badlands", "Furious Shadowforge Digger" },
  { "Comfortable Leather Hat", "Expert", "Leatherworking", 195, "Badlands", "Garek" },
  { "Mageweave Bag", "Expert", "Tailoring", 205, "Badlands", "Rigglefuzz" },
  { "Shadow Oil", "Expert", "Alchemy", 190, "Swamp of Sorrows", "Mukomonji" },
  { "Mithril Frag Bomb", "Expert", "Engineering", 215, "Swamp of Sorrows", "Bullets Bigblast" },
  { "Big Voodoo Mask", "Expert", "Leatherworking", 215, "Swamp of Sorrows", "Mukomonji" },
  { "Orange Martial Shirt", "Expert", "Tailoring", 190, "Swamp of Sorrows", "Bullets Bigblast" },
  { "Elixir of Agility", "Expert", "Alchemy", 205, "The Hinterlands", "Juo" },
  { "Mechanical Repair Kit", "Expert", "Engineering", 200, "The Hinterlands", "Rhapsody Shindigger" },
  { "Turtle Scale Breastplate", "Expert", "Leatherworking", 205, "The Hinterlands", "Juo" },
  { "Cindercloth Robe", "Expert", "Tailoring", 205, "The Hinterlands", "Atal'ai Exile" },
  { "Wildvine Potion", "Expert", "Alchemy", 225, "Un'Goro Crater", "Spark Nilminer" },
  { "Heavy Mithril Axe", "Expert", "Blacksmithing", 210, "Un'Goro Crater", "Torwa Pathfinder" },
  { "Thick Leather Ammo Pouch", "Expert", "Leatherworking", 220, "Un'Goro Crater", "Nergal" },
  { "Earthen Silk Belt", "Expert", "Tailoring", 180, "Un'Goro Crater", "Petra Grossen" },
  { "Catseye Draught", "Expert", "Alchemy", 220, "Feralas", "Scout Raroul" },
  { "Blue Glittering Axe", "Expert", "Blacksmithing", 220, "Feralas", "Scout Raroul" },
  { "Catseye Ultra Goggles", "Expert", "Engineering", 240, "Feralas", "Scout Raroul" },

  { "Dreamless Sleep Potion", "Artisan", "Alchemy", 245, "Blasted Lands", "Kum'isha the Collector" },
  { "Radiant Belt", "Artisan", "Blacksmithing", 255, "Blasted Lands", "Kum'isha the Collector" },
  { "Runecloth Bag", "Artisan", "Tailoring", 230, "Blasted Lands", "Kum'isha the Collector" },
  { "Draught of Detect Demon", "Artisan", "Alchemy", 265, "Deadwind Pass", "Hastings" },
  { "Runic Leather Headband", "Artisan", "Leatherworking", 285, "Deadwind Pass", "Hastings" },
  { "Tuxedo Jacket", "Artisan", "Tailoring", 155, "Deadwind Pass", "Hastings" },
  { "Gift of Arthas", "Artisan", "Alchemy", 255, "Eastern Plaguelands", "Adon" },
  { "Wicked Leather Bracers", "Artisan", "Leatherworking", 260, "Eastern Plaguelands", "Quartermaster Miranda Breechlock" },
  { "Truesilver Transformer", "Artisan", "Engineering", 270, "Silithus", "Khur Hornstriker" },
  { "Shadoweave Mask", "Artisan", "Tailoring", 215, "Silithus", "Hermit Ortell" },
  { "Potion of Demonslaying", "Artisan", "Alchemy", 265, "Azshara", "Archmage Xylem" },
  { "Runecloth Boots", "Artisan", "Tailoring", 250, "Burning Steppes", "Gorzeeki Wildeyes" },
  { "Runic Leather Bracers", "Artisan", "Leatherworking", 270, "Western Plaguelands", "Fallen Adventurer" },
}

local SEALED = {
  ["Sealed Journeyman's Writ"] = "Journeyman",
  ["Sealed Expert's Writ"] = "Expert",
  ["Sealed Artisan's Writ"] = "Artisan",
}

local ordersByName = {}
for _, o in ipairs(ORDERS) do
  ordersByName[o[1]] = { item = o[1], tier = o[2], profession = o[3], skill = o[4], zone = o[5], customer = o[6], qty = o[7] or 1 }
end

-- Saved: orders[item] = { tier, qty, seen } learned in game; rolls[tier][item] =
-- times a sealed writ of that tier opened into it; delivered[charKey][item] =
-- when that order may be delivered again.
local function RepDB()
  local db = DB()
  db.orders = db.orders or {}
  db.rolls = db.rolls or {}
  db.delivered = db.delivered or {}
  return db
end

-- The order named by an item or quest title: "Craftsman's Writ: Blue Overalls"
-- (Forever) or "Craftsman's Writ - Blue Overalls" (the old Argent Dawn writs).
local function OrderName(name)
  return type(name) == "string" and name:match("^Craftsman's Writ%s*[:%-]%s*(.+)$") or nil
end

local function Order(item)
  local o = ordersByName[item]
  local seen = RepDB().orders[item]
  if seen then
    o = o or { item = item }
    if seen.tier then o.tier = seen.tier end
    if seen.qty then o.qty = seen.qty end
    o.learned = true
  end
  return o
end

-- Your standing with the supply faction, from the reputation panel:
-- { name, value (counted from Neutral), standing label, next threshold }.
function Commerce.Standing()
  local function Read(name, value)
    if not name or not FACTIONS[name] or not value then return nil end
    local nextAt, label = nil, "Neutral"
    for _, t in ipairs(THRESHOLDS) do
      if value >= t[1] then label = t[2] elseif not nextAt then nextAt = t end
    end
    return { name = name, value = value, label = label, next = nextAt }
  end
  if C_Reputation and C_Reputation.GetNumFactions and C_Reputation.GetFactionDataByIndex then
    local ok, n = pcall(C_Reputation.GetNumFactions)
    for i = 1, ok and n or 0 do
      local okd, d = pcall(C_Reputation.GetFactionDataByIndex, i)
      local s = okd and d and Read(d.name, d.currentStanding)
      if s then return s end
    end
  end
  if GetNumFactions and GetFactionInfo then
    local ok, n = pcall(GetNumFactions)
    for i = 1, ok and n or 0 do
      local okd, name, _, _, _, _, value = pcall(GetFactionInfo, i)
      local s = okd and Read(name, value)
      if s then return s end
    end
  end
  return nil
end

-- Writ quests in the log give each order's real quantity ("Blue Overalls: 0/1").
local function ReadQuestLog()
  if not (GetNumQuestLogEntries and GetQuestLogTitle and GetQuestLogLeaderBoard) then return end
  local ok, n = pcall(GetNumQuestLogEntries)
  for i = 1, ok and n or 0 do
    local okt, title, _, _, isHeader = pcall(GetQuestLogTitle, i)
    local item = okt and not isHeader and OrderName(title)
    if item then
      local okb, text = pcall(GetQuestLogLeaderBoard, 1, i)
      local need = okb and type(text) == "string" and tonumber(text:match("/%s*(%d+)"))
      if need then
        local seen = RepDB().orders[item] or {}
        seen.qty, seen.seen = need, time()
        RepDB().orders[item] = seen
      end
    end
  end
end

-- Deliveries: the completed quest's title names the order; it can be delivered
-- again after the daily reset.
local completingTitle
ns.RegisterEvent("QUEST_COMPLETE", function()
  completingTitle = GetTitleText and GetTitleText() or nil
end)
ns.RegisterEvent("QUEST_TURNED_IN", function(questID)
  local title = completingTitle
  if (not title) and questID and C_QuestLog and C_QuestLog.GetTitleForQuestID then
    title = C_QuestLog.GetTitleForQuestID(questID)
  end
  completingTitle = nil
  local item = OrderName(title)
  if not item or not ns.charKey then return end
  local reset = GetQuestResetTime and GetQuestResetTime() or 0
  local db = RepDB()
  db.delivered[ns.charKey] = db.delivered[ns.charKey] or {}
  db.delivered[ns.charKey][item] = time() + (reset > 0 and reset or 86400)
  ns.Fire("COMMERCE_UPDATED")
end)
ns.RegisterEvent("QUEST_LOG_UPDATE", function() ns.Debounce("commerce-questlog", 1, ReadQuestLog) end)

local function DeliveredToday(item)
  local mine = ns.charKey and RepDB().delivered[ns.charKey]
  local untilT = mine and mine[item]
  return untilT and untilT > time()
end

-- Openings: when a sealed writ leaves your bags as a named writ arrives, the
-- named writ is what it rolled. New orders are filed under that tier.
local lastWrits
local function CountWrits()
  local rec = ns.db and ns.charKey and ns.db.chars[ns.charKey]
  local sealed, named = {}, {}
  for itemID, count in pairs(rec and rec.bags or {}) do
    local info = ns.ItemInfo(itemID)
    local name = info and info.name
    if name then
      if SEALED[name] then sealed[SEALED[name]] = (sealed[SEALED[name]] or 0) + count
      else
        local item = OrderName(name)
        if item then named[item] = (named[item] or 0) + count end
      end
    end
  end
  return sealed, named
end

local function NoteOpenings()
  local sealed, named = CountWrits()
  if lastWrits then
    for tier, before in pairs(lastWrits.sealed) do
      local opened = before - (sealed[tier] or 0)
      if opened > 0 then
        for item, count in pairs(named) do
          local gained = count - (lastWrits.named[item] or 0)
          if gained > 0 and opened > 0 then
            local take = math.min(gained, opened)
            local db = RepDB()
            db.rolls[tier] = db.rolls[tier] or {}
            db.rolls[tier][item] = (db.rolls[tier][item] or 0) + take
            if not ordersByName[item] then
              local seen = db.orders[item] or {}
              seen.tier = seen.tier or tier
              db.orders[item] = seen
            end
            opened = opened - take
          end
        end
      end
    end
  end
  lastWrits = { sealed = sealed, named = named }
end
ns.On("INVENTORY_UPDATED", function() if ns.db then NoteOpenings() end end)

-- Cheapest way to get the requested items for an order (buy, vendor or craft).
local function OrderItemCost(o)
  local itemID = ns.ItemIDByName(o.item)
  if not itemID then return nil end
  local unit, source, detail = ns.Pricing.ReagentCost(itemID, 0, nil, o.qty or 1)
  if not unit then return nil, nil, nil, itemID end
  return unit * (o.qty or 1), source, detail, itemID
end

local function ItemCostOnAH(name)
  local id = ns.ItemIDByName(name)
  if not id then return nil end
  local price, _, got, source = ns.Pricing.AcquireCost(ns.KeyFor(id, 0), 1)
  return price, source == "listings" and got and got > 0, id
end

-- Every order of a tier GoldHound knows, shipped and learned.
local function OrdersOfTier(tier)
  local list, seen = {}, {}
  for _, o in ipairs(ORDERS) do
    local full = Order(o[1])
    if full.tier == tier then table.insert(list, full); seen[o[1]] = true end
  end
  for item, s in pairs(RepDB().orders) do
    if not seen[item] and s.tier == tier then table.insert(list, Order(item)) end
  end
  return list
end

-- Average cost of the item a sealed writ of this tier asks for, weighted by
-- how often each order has been rolled (each known order counts once more, so
-- an order never seen still counts). Returns copper, orders priced, orders known.
local function SealedItemCost(tier)
  local rolls = RepDB().rolls[tier] or {}
  local sum, weight, priced, known = 0, 0, 0, 0
  for _, o in ipairs(OrdersOfTier(tier)) do
    known = known + 1
    local cost = OrderItemCost(o)
    if cost then
      local w = 1 + (rolls[o.item] or 0)
      sum, weight, priced = sum + cost * w, weight + w, priced + 1
    end
  end
  if weight == 0 then return nil, 0, known end
  return sum / weight, priced, known
end

local function RepRow(t)
  local rep = t.rep
  t.net = t.total and (t.total - (t.pouch or 0)) or nil
  t.perRep = t.net and rep and rep > 0 and t.net / rep or nil
  return t
end

-- Every way to gain reputation you can act on now: writs you hold or can buy,
-- sealed writs, and receipts. One row each.
function Commerce.RepRows()
  local rows = {}
  if not ns.db then return rows end
  local standing = Commerce.Standing()
  local rec = ns.db.chars[ns.charKey]
  local _, held = CountWrits()

  -- Named orders: held, or listed on the auction house.
  local names = {}
  for item in pairs(held) do names[item] = true end
  for name in pairs(ns.scan and ns.scan.byName or {}) do
    local item = OrderName(name)
    if item then names[item] = true end
  end
  for item in pairs(names) do
    local o = Order(item) or { item = item, qty = 1 }
    local writName = "Craftsman's Writ: " .. item
    local have = held[item] or 0
    local writPrice, listed, writID = ItemCostOnAH(writName)
    local writCost = have > 0 and 0 or writPrice
    if have > 0 or writPrice then -- a writ you can neither use nor buy is no option
    local itemCost, source, detail, itemID = OrderItemCost(o)
    local info = writID and ns.ItemInfo(writID)
    table.insert(rows, RepRow({
      kind = "writ", name = writName, item = item, order = o, tier = o.tier, rep = o.tier and REP[o.tier],
      have = have, writPrice = writPrice, writListed = listed, writCost = writCost,
      itemCost = itemCost, source = source, detail = detail, itemID = itemID or writID, requestedID = itemID,
      pouch = o.tier and POUCH[o.tier] or 0, total = writCost and itemCost and writCost + itemCost or nil,
      done = DeliveredToday(item), link = info and info.link, icon = info and info.icon,
    }))
    end
  end

  -- Sealed writs, by tier: held or listed.
  for sealedName, tier in pairs(SEALED) do
    local price, listed, id = ItemCostOnAH(sealedName)
    local have = id and ns.Inventory.Count(id) or 0
    if have > 0 or price then
      local avg, priced, known = SealedItemCost(tier)
      local info = id and ns.ItemInfo(id)
      local writCost = have > 0 and 0 or price
      table.insert(rows, RepRow({
        kind = "sealed", name = sealedName, tier = tier, rep = REP[tier], have = have,
        writPrice = price, writListed = listed, writCost = writCost, itemCost = avg,
        priced = priced, known = known, itemID = id, pouch = POUCH[tier],
        total = writCost and avg and writCost + avg or nil,
        link = info and info.link, icon = info and info.icon,
      }))
    end
  end

  -- Forged Delivery Receipt: 15 Favor plus the cheapest empty crate.
  local favorPrice = Commerce.FavorPrice()
  local crate
  for _, r in ipairs(Commerce.CrateRows()) do
    if r.crateCost and (not crate or r.crateCost < crate.crateCost) then crate = r end
  end
  local receiptFavor = favorPrice and RECEIPT_FAVOR * favorPrice or nil
  table.insert(rows, RepRow({
    kind = "receipt", name = "Forged Delivery Receipt", rep = RECEIPT_REP, have = 0,
    writCost = receiptFavor, itemCost = crate and crate.crateCost, crateName = crate and crate.short,
    favorPrice = favorPrice, pouch = RECEIPT_SILVER,
    total = receiptFavor and crate and receiptFavor + crate.crateCost or nil,
    locked = not (standing and standing.value >= 3000),
    itemID = crate and crate.itemID, link = crate and crate.link, icon = crate and crate.icon,
  }))
  return rows, standing
end

function Commerce.RepRowText(r)
  if r.kind == "receipt" then return "Forged Delivery Receipt + " .. (r.crateName and ("empty " .. r.crateName .. " crate") or "an empty crate") end
  if r.kind == "sealed" then return r.name end
  return r.item .. ((r.order and r.order.qty and r.order.qty > 1) and (" x" .. r.order.qty) or "")
end

function Commerce.RepStatus(r)
  if r.kind == "receipt" then return r.locked and "|cffff6060needs Friendly|r" or "no daily limit" end
  if r.done then return "|cff9d9d9ddone today|r" end
  if r.kind == "sealed" then return r.have > 0 and "open it" or "random order" end
  return r.have > 0 and "|cff60ff60ready|r" or "buy writ"
end

-- The cheapest way to the next standing: today's writs cheapest first (one per
-- order; a writ costing more per point than a receipt is skipped), then
-- receipts for the rest once Friendly.
function Commerce.RepPlan(rows, standing, targetValue, targetLabel)
  if not standing then return nil end
  targetValue = targetValue or (standing.next and standing.next[1])
  if not targetValue or standing.value >= targetValue then return nil end
  local need = targetValue - standing.value
  local receipt
  for _, r in ipairs(rows) do if r.kind == "receipt" then receipt = r end end
  local writs, usedOrders = {}, {}
  for _, r in ipairs(rows) do
    if r.kind == "writ" and r.perRep and not r.done and not usedOrders[r.item] then table.insert(writs, r) end
  end
  table.sort(writs, function(a, b) return a.perRep < b.perRep end)
  local plan = { need = need, target = targetLabel or (standing.next and standing.next[2]), writs = 0, writRep = 0, writGold = 0, receipts = 0, receiptGold = 0 }
  local left = need
  for _, r in ipairs(writs) do
    if left <= 0 then break end
    if receipt and receipt.perRep and not receipt.locked and r.perRep > receipt.perRep then break end
    usedOrders[r.item] = true
    plan.writs, plan.writRep, plan.writGold = plan.writs + 1, plan.writRep + r.rep, plan.writGold + r.net
    left = left - r.rep
  end
  if left > 0 and receipt and receipt.perRep then
    if receipt.locked and standing.value + plan.writRep < 3000 then
      plan.receiptsLocked = true -- receipts need Friendly first
    else
      plan.receipts = math.ceil(left / RECEIPT_REP)
      plan.receiptGold = plan.receipts * receipt.net
      plan.receiptFavor = plan.receipts * RECEIPT_FAVOR
      left = left - plan.receipts * RECEIPT_REP
    end
  end
  plan.left = math.max(0, left)
  return plan
end

function Commerce.RepFooter(rows, standing)
  if not rows then rows, standing = Commerce.RepRows() end
  local parts = {}
  if standing then
    table.insert(parts, ("%s: %s, %s rep%s."):format(standing.name, standing.label, BreakUpLargeNumbers and BreakUpLargeNumbers(standing.value) or tostring(standing.value),
      standing.next and (" (%s at %s)"):format(standing.next[2], BreakUpLargeNumbers and BreakUpLargeNumbers(standing.next[1]) or tostring(standing.next[1])) or ""))
  else
    table.insert(parts, "Standing not known yet: open the reputation panel once.")
  end
  local plan = Commerce.RepPlan(rows, standing)
  if plan then
    local bits = {}
    if plan.writs > 0 then table.insert(bits, ("%d writ%s today (%d rep) for %s"):format(plan.writs, plan.writs == 1 and "" or "s", plan.writRep, ns.Money(plan.writGold))) end
    if plan.receipts > 0 then table.insert(bits, ("%d receipts (%d Favor) for %s"):format(plan.receipts, plan.receiptFavor, ns.Money(plan.receiptGold))) end
    if #bits > 0 then
      table.insert(parts, ("Cheapest to %s: %s%s."):format(plan.target, table.concat(bits, ", then "), plan.left > 0 and (", %d rep still to find"):format(plan.left) or ""))
    end
    if plan.receiptsLocked then table.insert(parts, "Receipts unlock at Friendly.") end
  end
  return table.concat(parts, " ")
end

-------------------------------------------------------------------------------
-- Buying: crates, writs and what fills them. Every purchase goes through
-- GoldHound's usual buyer, so each one is confirmed in a popup and refused if
-- the price has jumped since the scan. A stack of a commodity is one
-- purchase; separate listings are bought one after another, and cancelling a
-- popup stops the rest.
-------------------------------------------------------------------------------
local queue = {}
local pump

local function StopQueue(why)
  if #queue > 0 and why then ns.Print(why) end
  queue = {}
  if pump then pump:Cancel(); pump = nil end
end

local function Pump()
  if ns.Buy.IsBusy() then return end
  if ns.Buy.cancelled then StopQueue("Stopped buying: purchase cancelled.") return end
  local job = table.remove(queue, 1)
  if not job then StopQueue() return end
  job()
end

local function Enqueue(jobs)
  if #jobs == 0 then return end
  ns.Buy.cancelled = false
  for _, j in ipairs(jobs) do table.insert(queue, j) end
  if not pump then pump = C_Timer.NewTicker(0.5, Pump) end
  Pump()
end

ns.RegisterEvent("AUCTION_HOUSE_CLOSED", function() StopQueue() end)

-- Buys `qty` of an item at the cheapest prices from the last scan.
function Commerce.BuyItem(itemID, qty, name)
  if not itemID or not qty or qty < 1 then return end
  if not ns.ahOpen then ns.Print("Open the auction house first.") return end
  local info = ns.ItemInfo(itemID)
  name = name or (info and info.name) or ("item " .. itemID)
  local key = ns.KeyFor(itemID, 0)
  if ns.IsCommodity(itemID) then
    local avg, dearest, got, source = ns.Pricing.AcquireCost(key, qty)
    if not avg or source ~= "listings" or (got or 0) <= 0 then ns.Print("No %s listed in the last scan.", name) return end
    if got < qty then ns.Print("Only %d %s listed in the last scan; buying those.", got, name) end
    local n = math.min(qty, got)
    Enqueue({ function() ns.Buy.Commodity(itemID, n, dearest, name, { expectedUnit = avg }) end })
    return
  end
  local agg = ns.Pricing.Listings(key)
  local picks = {}
  for _, l in ipairs(agg and agg.listings or {}) do
    if l.buyout > 0 and not ns.Pricing.IsMine(l.owner) then
      table.insert(picks, l)
      if #picks >= qty then break end
    end
  end
  if #picks == 0 then ns.Print("No %s listed in the last scan.", name) return end
  if #picks < qty then ns.Print("Only %d %s listed in the last scan; buying those.", #picks, name) end
  local jobs = {}
  for _, l in ipairs(picks) do table.insert(jobs, function() ns.Buy.Listing(l) end) end
  Enqueue(jobs)
end

-- Gets `count` of an item the cheapest way GoldHound found: buys it, adds the
-- crafts to the Plan tab (which lists their materials to buy), or says which
-- vendor item to buy.
local function Obtain(itemID, count, name, source, detail)
  if source == "craft" and detail then
    local r = ns.db.recipes[detail]
    local avgOut = r and (((r.qmin or 1) + (r.qmax or r.qmin or 1)) / 2) or 1
    local crafts = math.ceil(count / math.max(avgOut, 0.0001))
    if ns.UI and ns.UI.ShowShopping then ns.UI.ShowShopping(detail, crafts) end
    ns.Print("Added %d craft%s of %s to the Plan tab; it lists the materials to buy.", crafts, crafts == 1 and "" or "s", (r and r.name) or name)
    local cooldown = ns.Cooldowns.State(detail)
    if cooldown and crafts > 1 then
      ns.Print("%s has a %s cooldown: one craft per character each time (%s).", (r and r.name) or name, ns.Cooldowns.Text(cooldown.duration), ns.Cooldowns.StateText(cooldown))
    end
  elseif source == "vendor" then
    ns.Print("%d %s is cheapest from a vendor.", count, name)
  elseif itemID then
    Commerce.BuyItem(itemID, count, name)
  else
    ns.Print("No price for %s yet; scan the auction house.", name)
  end
end

-- Row actions. `n` is the quantity from the Commerce tab's box.
function Commerce.BuyCrates(row, n)
  if not row.crate or not CrateID(row.crate) then ns.Print("GoldHound has not seen this crate's item yet.") return end
  Commerce.BuyItem(CrateID(row.crate), n, row.name)
end

function Commerce.FillCrates(row, n)
  local o = row.best
  if not o or not o.cost then ns.Print("No fill for %s has a price yet.", row.short) return end
  Obtain(o.itemID, o.qty * n, o.name, o.source, o.detail)
end

function Commerce.BuyWrits(row, n)
  if row.kind == "receipt" then
    local crate = row.crateName and byShort[row.crateName]
    if not crate or not CrateID(crate) then ns.Print("No empty crate price yet.") return end
    Commerce.BuyItem(CrateID(crate), n, crate.name)
    return
  end
  local id = ns.ItemIDByName(row.name)
  if not id then ns.Print("%s is not listed.", row.name) return end
  Commerce.BuyItem(id, n, row.name)
end

function Commerce.FillWrits(row, n)
  if row.kind ~= "writ" or not row.order then return end
  local count = (row.order.qty or 1) * n
  if not row.requestedID and row.source ~= "craft" then ns.Print("GoldHound has not seen %s yet; scan the auction house.", row.item) return end
  Obtain(row.requestedID, count, row.item, row.source, row.detail)
end

-------------------------------------------------------------------------------
-- Recipes: which Commerce Authority recipes to buy first.
--
-- For a recipe whose product sells on the auction house, the payback is what
-- it takes to own the recipe (its Favor at the Favor view's cheapest price,
-- plus the cheapest route to the reputation it needs) divided by the daily
-- profit: profit per craft (sale price less the cut, deposit and materials)
-- times how many sell a day. Bind-on-pickup products cannot be sold, so those
-- recipes are listed for your own use with their craft cost.
--
-- Shipped from player guides (November 2026): every Alchemy recipe with its
-- reagents, and every Tailoring pattern (reagents unknown). Reputation needs
-- are not published; they are guessed from the price (30-45 Favor: none,
-- 60-120: Friendly, 90 and 180+: Honored) until a vendor's tooltip says. What
-- the game shows overrides the seed: the vendor window gives each recipe's
-- Favor price and reputation, recipe tooltips give skill and reagents, and the
-- profession window gives exact materials.
-------------------------------------------------------------------------------
local VIALS = { ["Empty Vial"] = 3371, ["Leaded Vial"] = 3372, ["Crystal Vial"] = 8925, ["Imbued Vial"] = 18256 }

-- { product, skill, favor, { {reagent, qty}, ... } or nil }
local ALCHEMY = {
  { "Elixir of Lesser Spirit", 65, 45, { { "Wild Steelbloom", 2 }, { "Mageroyal", 1 }, { "Empty Vial", 1 } } },
  { "Lesser Mageblood Elixir", 75, 45, { { "Kingsblood", 3 }, { "Empty Vial", 1 } } },
  { "Elixir of Lesser Intellect", 95, 45, { { "Kingsblood", 3 }, { "Leaded Vial", 1 } } },
  { "Lesser Cleric's Elixir", 95, 45, { { "Kingsblood", 2 }, { "Liferoot", 2 }, { "Leaded Vial", 1 } } },
  { "Lesser Arcane Elixir", 120, 45, { { "Kingsblood", 4 }, { "Leaded Vial", 1 } } },
  { "Mender's Potion", 130, 45, { { "Wintersbite", 2 }, { "Firebloom", 2 }, { "Leaded Vial", 1 } } },
  { "Spellblasting Potion", 135, 45, { { "Wild Steelbloom", 1 }, { "Grave Moss", 1 }, { "Empty Vial", 1 } } },
  { "Frenzy Potion", 140, 45, { { "Fadeleaf", 2 }, { "Briarthorn", 2 }, { "Leaded Vial", 1 } } },
  { "Elixir of Greater Spirit", 165, 120, { { "Arthas' Tears", 3 }, { "Purple Lotus", 2 }, { "Crystal Vial", 1 } } },
  { "Greater Mageblood Elixir", 175, 120, { { "Blindweed", 3 }, { "Arthas' Tears", 2 }, { "Crystal Vial", 1 } } },
  { "Disorienting Smog Potion", 180, 120, nil },
  { "Greater Cleric's Elixir", 195, 120, { { "Arthas' Tears", 3 }, { "Purple Lotus", 1 }, { "Crystal Vial", 1 } } },
  { "Elixir of Greater Fortitude", 200, 120, { { "Sungrass", 4 }, { "Crystal Vial", 1 } } },
  { "Dragonfire Potion", 245, 120, { { "Mountain Silversage", 2 }, { "Firebloom", 2 }, { "Crystal Vial", 1 } } },
  { "Elixir of the Phalanx", 250, 180, { { "Golden Sansam", 2 }, { "Sungrass", 4 }, { "Crystal Vial", 1 } } },
  { "Caustic Smog Potion", 265, 180, { { "Ghost Mushroom", 2 }, { "Grave Moss", 2 }, { "Crystal Vial", 1 } } },
  { "Elixir of Cunning", 275, 180, { { "Dreamfoil", 3 }, { "Gromsblood", 2 }, { "Crystal Vial", 1 } } },
  { "Elixir of Ferocity", 275, 180, { { "Gromsblood", 3 }, { "Ghost Mushroom", 1 }, { "Crystal Vial", 1 } } },
  { "Elixir of Sages", 275, 180, { { "Dreamfoil", 4 }, { "Golden Sansam", 2 }, { "Imbued Vial", 1 } } },
  { "Elixir of the Whale", 275, 180, { { "Dreamfoil", 3 }, { "Gromsblood", 1 }, { "Crystal Vial", 1 } } },
  { "Potion of Venomous Blood", 275, 180, { { "Gromsblood", 3 }, { "Plaguebloom", 2 }, { "Crystal Vial", 1 } } },
  { "Elixir of the Owl", 280, 180, { { "Dreamfoil", 4 }, { "Mountain Silversage", 2 }, { "Imbued Vial", 1 } } },
  { "Major Mender's Potion", 280, 180, { { "Dreamfoil", 3 }, { "Sungrass", 1 }, { "Imbued Vial", 1 } } },
  { "Potion of Elemental Purging", 280, 180, { { "Firebloom", 2 }, { "Wintersbite", 2 }, { "Crystal Vial", 1 } } },
  { "Elixir of Nature Power", 285, 180, { { "Golden Sansam", 4 }, { "Sungrass", 2 }, { "Crystal Vial", 1 } } },
  { "Elixir of Wicked Regeneration", 285, 180, { { "Golden Sansam", 3 }, { "Dreamfoil", 2 }, { "Crystal Vial", 1 } } },
  { "Major Spellblasting Potion", 285, 180, { { "Dreamfoil", 2 }, { "Mountain Silversage", 1 }, { "Imbued Vial", 1 } } },
  { "Major Frenzy Potion", 290, 240, { { "Plaguebloom", 3 }, { "Blindweed", 2 }, { "Imbued Vial", 1 } } },
  { "Elixir of the Grizzly", 300, 240, nil },
}

-- Tailoring patterns: { skill, favor, products }. Reagents come from the game.
local TAILORING = {
  { 60, 30, { "Flame Boots", "Pearly Boots", "Pristine Boots", "Shadow Boots", "Shining Boots", "Silky Boots" } },
  { 75, 30, { "Flame Gloves", "Pearly Gloves", "Pristine Gloves", "Shadow Gloves", "Shining Gloves", "Silky Gloves" } },
  { 85, 30, { "Flame Sash", "Pearly Sash", "Pristine Sash", "Shadow Sash", "Shining Sash", "Silky Sash" } },
  { 100, 30, { "Flame Circlet", "Pearly Circlet", "Pristine Circlet", "Shadow Circlet", "Shining Circlet", "Silky Circlet" } },
  { 110, 30, { "Flame Gown", "Pearly Gown", "Pristine Gown", "Shadow Gown", "Shining Gown", "Silky Gown" } },
  { 125, 30, { "Flame Leggings", "Pearly Leggings", "Pristine Leggings", "Shadow Leggings", "Shining Leggings", "Silky Leggings" } },
  { 165, 60, { "Black Handwraps", "Fiery Handwraps", "Frothing Handwraps", "Golden Handwraps", "Radiant Handwraps" } },
  { 190, 60, { "Mageweave Reagent Bag" } },
  { 195, 60, { "Netherflame Shoulders", "Netherfroth Shoulders", "Nethergeld Shoulders", "Netherlight Shoulders", "Netherpearl Shoulders", "Nethershine Shoulders" } },
  { 205, 60, { "Netherflame Cuffs", "Netherfroth Cuffs", "Nethergeld Cuffs", "Netherlight Cuffs", "Netherpearl Cuffs", "Nethershine Cuffs" } },
  { 215, 60, { "Black Waistcord", "Fiery Waistcord", "Frothing Waistcord", "Golden Waistcord", "Radiant Waistcord", "Gilded Waistcord", "Runecloth Reagent Bag" } },
  { 235, 90, { "Black Sandals", "Fiery Sandals", "Frothing Sandals", "Golden Sandals", "Radiant Sandals", "Gilded Sandals" } },
}

local REP_VALUE = { Friendly = 3000, Honored = 9000, Revered = 21000, Exalted = 42000 }

local function RepGuess(favor)
  if favor <= 45 then return nil end
  if favor == 60 or favor == 120 then return "Friendly" end
  return "Honored"
end

-- recipesByItem[recipe item name] = seed record.
local recipeSeed = {}
local function AddSeed(prof, prefix, product, skill, favor, reagents, bop)
  recipeSeed[prefix .. product] = {
    item = prefix .. product, prof = prof, product = product, skill = skill, favor = favor,
    rep = RepGuess(favor), repGuessed = true, reagents = reagents, bop = bop,
  }
end
for _, r in ipairs(ALCHEMY) do AddSeed("Alchemy", "Recipe: ", r[1], r[2], r[3], r[4], false) end
for _, group in ipairs(TAILORING) do
  for _, product in ipairs(group[3]) do
    -- Tailored armour binds on pickup; the reagent bags are expected to trade.
    AddSeed("Tailoring", "Pattern: ", product, group[1], group[2], nil, not product:find("Bag", 1, true))
  end
end

-- Vendor window: Favor price and reputation of every recipe on sale, by item.
local function RecipeDB()
  local db = DB()
  db.vendor = db.vendor or {}
  return db
end

local function TooltipRep(lines)
  for _, line in ipairs(lines or {}) do
    local text = line.leftText and StripColour(line.leftText)
    local faction, level = text and text:match("^Requires (.-)%s*%-%s*(%a+)$")
    if faction and FACTIONS[faction] and REP_VALUE[level] then return level end
  end
  return nil
end

local function CaptureVendor()
  if not ns.db or type(GetMerchantNumItems) ~= "function" then return end
  local okn, n = pcall(GetMerchantNumItems)
  local favorID = FavorID()
  local changed = false
  for i = 1, okn and n or 0 do
    local okc, costs = pcall(GetMerchantItemCostInfo, i)
    for j = 1, okc and costs or 0 do
      local okv, _, value, link, currencyName = pcall(GetMerchantItemCostItem, i, j)
      local isFavor = okv and (currencyName == FAVOR_NAME or (favorID and type(link) == "string" and tonumber(link:match("currency:(%d+)")) == favorID))
      if isFavor and value then
        local okl, itemLink = pcall(GetMerchantItemLink, i)
        local itemID = okl and ns.ItemIDFromLink(itemLink)
        if itemID then
          local entry = RecipeDB().vendor[itemID] or {}
          entry.favor, entry.t = value, time()
          entry.name = itemLink:match("%[(.-)%]") or entry.name
          if C_TooltipInfo and C_TooltipInfo.GetMerchantItem then
            local okt, data = pcall(C_TooltipInfo.GetMerchantItem, i)
            if okt and data then entry.rep = TooltipRep(data.lines) or false end
          end
          RecipeDB().vendor[itemID] = entry
          changed = true
        end
      end
    end
  end
  if changed then ns.Fire("COMMERCE_UPDATED") end
end
ns.RegisterEvent("MERCHANT_SHOW", function() C_Timer.After(0.5, CaptureVendor) end)
ns.RegisterEvent("MERCHANT_UPDATE", function() ns.Debounce("commerce-vendor", 0.8, CaptureVendor) end)

-- All recipes: the seed, with vendor and tooltip data laid over it, plus any
-- Favor recipe a vendor showed that the seed lacks.
local function AllRecipes()
  local list, byItem = {}, {}
  for name, seed in pairs(recipeSeed) do
    local r = {}
    for k, v in pairs(seed) do r[k] = v end
    byItem[name] = r
    table.insert(list, r)
  end
  for itemID, v in pairs(RecipeDB().vendor) do
    local info = ns.ItemInfo(itemID)
    local name = (info and info.name) or v.name
    local parsed = ns.Recipes and ns.Recipes.Parse(itemID)
    if name and parsed and parsed.prof then
      local r = byItem[name]
      if not r then
        r = { item = name, prof = parsed.prof, product = parsed.product or name:match(":%s*(.+)$") or name }
        byItem[name] = r
        table.insert(list, r)
      end
      r.itemID, r.favor, r.fromVendor = itemID, v.favor, true
      if v.rep ~= nil then r.rep, r.repGuessed = v.rep or nil, false end
      if parsed.skill and parsed.skill > 0 then r.skill = parsed.skill end
      if parsed.product then r.product = parsed.product end
      if parsed.reagents and #parsed.reagents > 0 then r.tooltipReagents = parsed.reagents end
    end
  end
  return list
end

local function ReagentID(name)
  return VIALS[name] or seedNames[name] or ns.ItemIDByName(name)
end

-- Materials for one craft: from the profession window when it has the recipe,
-- else the recipe's tooltip, else the shipped list. Returns a recipe record
-- for Pricing.RecipeCost, whether every reagent is identified, and the source.
local function Schematic(r)
  local s = ns.Recipes and ns.Recipes.Schematic({ product = r.product, prof = r.prof })
  if s and s.reagents and #s.reagents > 0 then return s, true, "profession window" end
  local named, from = r.tooltipReagents, "recipe tooltip"
  if not named and r.reagents then
    named, from = {}, "guides"
    for _, x in ipairs(r.reagents) do table.insert(named, { name = x[1], qty = x[2] }) end
  end
  if not named then return nil, false, nil end
  local reagents, complete = {}, true
  for _, x in ipairs(named) do
    local id = ReagentID(x.name)
    if id then table.insert(reagents, { id, x.qty }) else complete = false end
  end
  return { reagents = reagents, qmin = 1, qmax = 1 }, complete, from
end

local function BindsOnPickup(productID, guess)
  if productID then
    local ok, _, _, _, _, _, _, _, _, _, _, _, _, _, bindType = pcall(C_Item.GetItemInfo, productID)
    if ok and bindType then return bindType == 1 end
  end
  return guess
end

-- One row per recipe for the professions your characters have.
function Commerce.RecipeRows()
  local rows = {}
  if not ns.db then return rows end
  local favorPrice = Commerce.FavorPrice()
  local balance = Commerce.Balance() or 0
  local repRows, standing = Commerce.RepRows()
  local repCost = {}
  local function RouteTo(level)
    if not level then return 0, true end
    if not standing then return nil, false end
    if standing.value >= REP_VALUE[level] then return 0, true end
    if repCost[level] == nil then
      local plan = Commerce.RepPlan(repRows, standing, REP_VALUE[level], level)
      repCost[level] = plan and { gold = plan.writGold + plan.receiptGold, complete = plan.left <= 0 and not plan.receiptsLocked, plan = plan } or false
    end
    local c = repCost[level]
    if not c then return nil, false end
    return c.gold, c.complete, c.plan
  end
  local cut = ns.settings.ahCut or 0.05
  for _, r in ipairs(AllRecipes()) do
    local crafters = ns.Chars.WithProfession(r.prof)
    if #crafters > 0 then
      local productID = ns.ItemIDByName(r.product)
      local schematic, complete, reagentSource = Schematic(r)
      if schematic and schematic.out then productID = productID or schematic.out end
      local craft = schematic and ns.Pricing.RecipeCost(schematic)
      local craftCost = craft and craft.perUnit
      local bop = BindsOnPickup(productID, r.bop)
      local sale, rate, net, profit, daily
      if productID and not bop then
        local key = ns.KeyFor(productID, 0)
        local market = ns.Pricing.GetMarket(key)
        local proven = ns.Pricing.ProvenPrice(key)
        sale = market and proven and math.min(market, proven) or market or proven
        rate = ns.Pricing.Rate(key)
        if sale then
          net = sale * (1 - cut) - (ns.Pricing.DepositEstimate(productID, 1) or 0)
          profit = craftCost and complete and net - craftCost or nil
          daily = profit and rate and profit * rate or nil
        end
      end
      local favorGold = favorPrice and r.favor and r.favor * favorPrice or nil
      local repGold, repComplete, repPlan = RouteTo(r.rep)
      local cost = favorGold and repGold and favorGold + repGold or nil
      local payback = cost and daily and daily > 0 and cost / daily or nil
      local learner = ns.Chars.CanDo(r.prof, r.skill or 0)
      local known = ns.Recipes and ns.Recipes.AlreadyKnown(r.prof, r.product)
      local status, ready
      if known then status = "known"
      elseif not learner then status = ("needs %s %d (best %d)"):format(r.prof, r.skill or 0, crafters[1].skill)
      elseif r.rep and not (standing and standing.value >= REP_VALUE[r.rep]) then status = "needs " .. r.rep
      elseif r.favor and balance < r.favor then status = ("%d more Favor"):format(r.favor - balance)
      else status, ready = "buy now", true end
      local info = productID and ns.ItemInfo(productID)
      table.insert(rows, {
        name = r.item, product = r.product, prof = r.prof, skill = r.skill, favor = r.favor, favorGold = favorGold,
        rep = r.rep, repGuessed = r.repGuessed, repGold = repGold, repComplete = repComplete, repPlan = repPlan,
        cost = cost, craftCost = craftCost, craftComplete = complete, reagentSource = reagentSource, craft = craft,
        bop = bop, sale = sale, net = net, profit = profit, rate = rate, daily = daily, payback = payback,
        learner = learner, crafters = crafters, known = known, status = status, ready = ready, fromVendor = r.fromVendor,
        itemID = productID or r.itemID, link = info and info.link, icon = info and info.icon,
      })
    end
  end
  return rows, standing
end

-- What to buy first: the quickest payback, and the quickest you can buy now.
function Commerce.RecipeFooter(rows)
  rows = rows or Commerce.RecipeRows()
  local best, bestNow
  for _, r in ipairs(rows) do
    if r.payback and not r.known then
      if not best or r.payback < best.payback then best = r end
      if r.ready and (not bestNow or r.payback < bestNow.payback) then bestNow = r end
    end
  end
  local function Describe(r)
    local extra = r.rep and r.repGold and r.repGold > 0 and (", plus %s of reputation to %s"):format(ns.Money(r.repGold), r.rep) or ""
    return ("%s pays back in %s (%d Favor, about %s%s; %s a day)"):format(r.product, Commerce.DaysText(r.payback), r.favor or 0, ns.Money(r.favorGold or 0), extra, ns.Money(r.daily))
  end
  local parts = {}
  if best then table.insert(parts, "Aim for: " .. Describe(best) .. ".") end
  if bestNow and bestNow ~= best then table.insert(parts, "Best you can buy now: " .. Describe(bestNow) .. ".") end
  if #parts == 0 then
    return "No payback yet: needs Favor and product prices and sale rates. Scan the auction house a few times and open the Commerce vendors once."
  end
  return table.concat(parts, " ")
end

function Commerce.DaysText(days)
  if not days then return "?" end
  if days < 1 then return ("%.0f hours"):format(math.max(1, days * 24)) end
  if days < 10 then return ("%.1f days"):format(days) end
  return ("%.0f days"):format(days)
end
