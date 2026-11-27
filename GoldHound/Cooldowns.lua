-- GoldHound: crafting cooldowns (Mooncloth, transmutes and the like).
-- A cooldown craft can be made once per cooldown per character, so it is a
-- limited supply of its product: GoldHound uses the craft while characters
-- have it ready and buys the rest from the auction house, suggests the craft
-- only when a character has it ready, and leaves it out of levelling plans.
--
-- Each character's next ready time is read from the profession window when it
-- opens (and again after every craft). A recipe's cooldown length is the
-- longest time left GoldHound has seen on it, which right after a craft is
-- the whole cooldown. Until one has been seen, a few well-known cooldown
-- recipes are recognised by name.
local ADDON, ns = ...
local Cooldowns = {}
ns.Cooldowns = Cooldowns

local DAY = 86400
-- Known cooldown crafts, by recipe name, until the game shows the real length.
local KNOWN = {
  ["Mooncloth"] = 4 * DAY,
  ["Transmute: Arcanite"] = 2 * DAY,
}
-- Recipe names starting with these are cooldown crafts too.
local PREFIXES = {
  ["Transmute: "] = DAY,
}

-- cooldowns[charKey][recipeID] = time the character can craft it again.
local function DB()
  ns.db.cooldowns = ns.db.cooldowns or {}
  return ns.db.cooldowns
end

-- Cooldown length in seconds for a recipe record, or nil if it has none.
function Cooldowns.Duration(r)
  if not r then return nil end
  local known = r.name and KNOWN[r.name]
  if not known and r.name then
    for prefix, d in pairs(PREFIXES) do
      if r.name:find(prefix, 1, true) == 1 then known = d break end
    end
  end
  if r.cd and known then return math.max(r.cd, known) end
  return r.cd or known
end

function Cooldowns.Is(recipeID)
  return Cooldowns.Duration(ns.db and ns.db.recipes[recipeID]) ~= nil
end

-- Called by the profession capture for each learned recipe of the open
-- profession, on the current character.
function Cooldowns.Record(recipeID, r)
  if not (C_TradeSkillUI and C_TradeSkillUI.GetRecipeCooldown) then return end
  local ok, remaining = pcall(C_TradeSkillUI.GetRecipeCooldown, recipeID)
  if not ok then return end
  remaining = type(remaining) == "number" and remaining or 0
  if remaining > 0 then
    -- Rounded up to the hour: just after a craft this is the whole cooldown.
    local length = math.ceil(remaining / 3600) * 3600
    if not r.cd or length > r.cd then r.cd = length end
  end
  if remaining > 0 or Cooldowns.Duration(r) then
    local mine = DB()[ns.charKey] or {}
    DB()[ns.charKey] = mine
    mine[recipeID] = time() + remaining
  end
end

-- For a cooldown recipe: { duration, ready = characters able to craft it now,
-- nextAt = when the next one is ready, chars = { {name, at, ready, unchecked} } }.
-- A character whose cooldown has never been read counts as ready but is
-- marked unchecked. Nil for recipes without a cooldown.
function Cooldowns.State(recipeID)
  local r = ns.db and ns.db.recipes[recipeID]
  local duration = Cooldowns.Duration(r)
  if not duration then return nil end
  local now = time()
  local state = { duration = duration, ready = 0, chars = {} }
  for charKey in pairs(r.chars or {}) do
    local rec = ns.db.chars[charKey]
    if rec and rec.realm == ns.realmName then
      local at = DB()[charKey] and DB()[charKey][recipeID]
      local isReady = not at or at <= now
      table.insert(state.chars, { name = rec.name or charKey, at = at, ready = isReady, unchecked = at == nil })
      if isReady then
        state.ready = state.ready + 1
      elseif not state.nextAt or at < state.nextAt then
        state.nextAt = at
      end
    end
  end
  table.sort(state.chars, function(a, b) return (a.at or 0) < (b.at or 0) end)
  return state
end

-- Whether a named character can craft a recipe now (true when it has no
-- cooldown or it has never been read), and when it can if not.
function Cooldowns.ReadyFor(recipeID, charName)
  if not Cooldowns.Is(recipeID) then return true end
  local _, charKey = ns.Chars.ByName(charName)
  local at = charKey and DB()[charKey] and DB()[charKey][recipeID]
  if not at or at <= time() then return true end
  return false, at
end

-- The cheapest cooldown craft for an item that a character has ready:
-- { recipeID, perUnit, avgOut, chars = { ready character names } }, or nil.
function Cooldowns.ReadyCraft(itemID)
  local best
  for _, recipeID in ipairs(ns.Pricing.RecipesFor(itemID)) do
    if Cooldowns.Is(recipeID) then
      local state = Cooldowns.State(recipeID)
      if state and state.ready > 0 then
        local craft = ns.Pricing.CraftCost(recipeID)
        if craft and craft.perUnit and (not best or craft.perUnit < best.perUnit) then
          local names = {}
          for _, c in ipairs(state.chars) do if c.ready then table.insert(names, c.name) end end
          best = { recipeID = recipeID, perUnit = craft.perUnit, avgOut = craft.avgOut or 1, chars = names }
        end
      end
    end
  end
  return best
end

-- "3d 4h", "5h 10m" or "12m".
function Cooldowns.Text(seconds)
  seconds = math.max(0, seconds or 0)
  local d, h, m = math.floor(seconds / DAY), math.floor(seconds % DAY / 3600), math.floor(seconds % 3600 / 60)
  if d > 0 then return h > 0 and ("%dd %dh"):format(d, h) or ("%dd"):format(d) end
  if h > 0 then return m > 0 and ("%dh %dm"):format(h, m) or ("%dh"):format(h) end
  return ("%dm"):format(math.max(1, m))
end

-- "ready on Pol Dot" / "next ready in 1d 3h (Pol Dot)".
function Cooldowns.StateText(state)
  if not state then return "" end
  local ready, unchecked = {}, false
  for _, c in ipairs(state.chars) do
    if c.ready then table.insert(ready, c.name) end
    if c.unchecked then unchecked = true end
  end
  local text
  if #ready > 0 then
    text = "ready on " .. table.concat(ready, ", ")
  elseif state.nextAt then
    local who = state.chars[1] and state.chars[1].name
    text = ("next ready in %s%s"):format(Cooldowns.Text(state.nextAt - time()), who and (" (" .. who .. ")") or "")
  else
    text = "no character knows it"
  end
  if unchecked then text = text .. " |cff9d9d9d(open the profession window to check)|r" end
  return text
end

-- /gh cooldowns: every cooldown recipe your characters know.
function Cooldowns.Report()
  local found = false
  for recipeID, r in pairs(ns.db.recipes) do
    if Cooldowns.Duration(r) and r.chars then
      local state = Cooldowns.State(recipeID)
      if state and #state.chars > 0 then
        found = true
        ns.Print("%s (every %s): %s", r.name or ("recipe " .. recipeID), Cooldowns.Text(state.duration), Cooldowns.StateText(state))
      end
    end
  end
  if not found then ns.Print("No cooldown crafts known. Open your profession windows so GoldHound can read them.") end
end
