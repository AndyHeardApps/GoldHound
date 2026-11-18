-- GoldHound: public API for other addons. Everything else in GoldHound lives in
-- the private namespace; this is the one table other addons may rely on, so it
-- stays small, versioned and never raises.
local ADDON, ns = ...

GoldHound = GoldHound or {}
GoldHound.API = GoldHound.API or {}
local API = GoldHound.API
API.version = 1

local function KeyFor(itemID, link)
  return ns.KeyFor(itemID, link and ns.SuffixFromLink(link) or 0)
end

-- Market value of one unit in copper (see the README, "Market value") and a
-- source tag: "floor", "typical", "low floor" or "last scan". Nil when the item
-- has not been seen on this realm's auction house. Pass the link when you have
-- it so random-suffix gear ("... of the Bear") is priced as that variant.
function API.MarketValue(itemID, link)
  itemID = tonumber(itemID)
  if not itemID or not ns.realm or not ns.Pricing then return nil end
  local ok, value, source = pcall(ns.Pricing.GetMarket, KeyFor(itemID, link))
  if ok then return value, source end
  return nil
end

-- Units sold per day on this realm when known, and whether that figure comes
-- from the "market" or from "yours" (your own sales).
function API.SaleRate(itemID, link)
  itemID = tonumber(itemID)
  if not itemID or not ns.realm or not ns.Pricing then return nil end
  local ok, rate, source = pcall(ns.Pricing.Rate, KeyFor(itemID, link))
  if ok then return rate, source end
  return nil
end

-- What a vendor pays for one unit, from the client's item cache; nil until the
-- item is cached.
function API.VendorSell(itemID)
  if not ns.Pricing then return nil end
  local ok, price = pcall(ns.Pricing.GetVendorSell, tonumber(itemID))
  if ok then return price end
  return nil
end

-- The auction house cut GoldHound applies to sales, as a fraction (0.05 = 5%).
function API.AHCut()
  return ns.settings and ns.settings.ahCut or 0.05
end
