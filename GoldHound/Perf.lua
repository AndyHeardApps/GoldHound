-- GoldHound: built-in profiler for tracking down frame hitches.
-- /gh perf turns it on. While on, every function in the addon's modules, every
-- event handler, internal callback and debounced timer is timed. Any call that
-- runs longer than 50 ms outside the background analysis job is reported in
-- chat with the chain of calls that took the time. Any frame longer than one
-- second is reported too, with how much of it was GoldHound's own code, so a
-- hitch from another addon or the garbage collector shows up as such.
-- /gh perf report lists the slowest and the most expensive functions.
local ADDON, ns = ...
local Perf = { on = false }
ns.Perf = Perf

local Clock = debugprofilestop or function() return os.clock() * 1000 end
local THRESHOLD_MS = 50
local HITCH_MS = 1000

-- Tiny functions called hundreds of thousands of times. Timing them would cost
-- more than they do and could cause hitches of its own.
local SKIP = {
  ["Pricing.IsMine"] = true, ["Pricing.GetEntry"] = true, ["Pricing.Listings"] = true,
  ["Pricing.RateText"] = true, ["Pricing.TrendText"] = true, ["Chart.ShortMoney"] = true,
}

local stack, depth = {}, 0
local stats = {}
local recent = {}
local tracked = 0 -- top-level GoldHound time since the last frame

local function Record(name, ms)
  local s = stats[name]
  if not s then s = { n = 0, total = 0, max = 0 }; stats[name] = s end
  s.n, s.total = s.n + 1, s.total + ms
  if ms > s.max then s.max = ms end
end

-- The slowest path down from a node: "UI.Refresh > Levelling.Plan > Pricing.CraftCost".
local function Heaviest(node)
  local best, bestMs
  for name, k in pairs(node.kids) do
    if not bestMs or k.ms > bestMs then best, bestMs = k, k.ms end
  end
  return best
end

local function Report(node, ms)
  local parts = {}
  local kids = {}
  for name, k in pairs(node.kids) do kids[#kids + 1] = { name, k.ms, k.n } end
  table.sort(kids, function(a, b) return a[2] > b[2] end)
  for i = 1, math.min(4, #kids) do
    parts[i] = ("%s %.0f ms%s"):format(kids[i][1], kids[i][2], kids[i][3] > 1 and (" (" .. kids[i][3] .. " calls)") or "")
  end
  local chain, k = { node.name }, Heaviest(node)
  while k do chain[#chain + 1] = k.name; k = Heaviest(k) end
  local msg = ("%s took %.0f ms"):format(node.name, ms)
  if #chain > 1 then msg = msg .. ". Slowest path: " .. table.concat(chain, " > ") end
  if #parts > 0 then msg = msg .. ". Inside: " .. table.concat(parts, ", ") end
  ns.Print("|cffff9900perf|r " .. msg)
  table.insert(recent, date("%H:%M:%S ") .. msg)
  while #recent > 20 do table.remove(recent, 1) end
end

local function Finish(node, t, ...)
  local ms = Clock() - t
  stack[depth] = nil
  depth = depth - 1
  Record(node.name, ms)
  local parent = stack[depth]
  if parent then
    local k = parent.kids[node.name]
    if not k then
      k = { name = node.name, ms = 0, n = 0, kids = node.kids }
      parent.kids[node.name] = k
    end
    k.ms, k.n = k.ms + ms, k.n + 1
    if ms >= (k.single or 0) then k.single, k.kids = ms, node.kids end
  else
    tracked = tracked + ms
    if ms >= THRESHOLD_MS then Report(node, ms) end
  end
  return ...
end

-- Runs fn(...) timed under `name`. Code inside the background analysis job is
-- not timed: it pauses between frames, so its wall time means nothing.
function Perf.Run(name, fn, ...)
  if not Perf.on or coroutine.running() then return fn(...) end
  depth = depth + 1
  local node = { name = name, kids = {} }
  stack[depth] = node
  return Finish(node, Clock(), fn(...))
end

-- Replaces every function in the addon's module tables with a timed wrapper.
local wrapped = false
local function WrapModules()
  if wrapped then return end
  wrapped = true
  for modName, mod in pairs(ns) do
    if type(mod) == "table" and mod ~= Perf and type(modName) == "string" and modName:match("^%u") and modName ~= "DEFAULTS" then
      for fnName, fn in pairs(mod) do
        local name = modName .. "." .. tostring(fnName)
        if type(fn) == "function" and not SKIP[name] then
          mod[fnName] = function(...) return Perf.Run(name, fn, ...) end
        end
      end
    end
  end
end

-- Frame hitches: compares the time between frames with GoldHound's share of it.
local watch = CreateFrame("Frame")
local lastFrame, lastMem
watch:SetScript("OnUpdate", function()
  local now = Clock()
  if Perf.on and lastFrame then
    local gap = now - lastFrame
    if gap >= HITCH_MS then
      local mem = collectgarbage("count")
      local msg = ("Frame hitch of %.1f s. GoldHound code ran for %.0f ms of it. Lua memory %.0f MB (%+.0f MB since the frame before)."):format(
        gap / 1000, tracked, mem / 1024, (mem - (lastMem or mem)) / 1024)
      if tracked < gap * 0.5 then
        msg = msg .. " Most of the hitch was outside GoldHound's timed code (another addon, the game, garbage collection, or an untimed GoldHound hook)."
      end
      ns.Print("|cffff9900perf|r " .. msg)
      table.insert(recent, date("%H:%M:%S ") .. msg)
      while #recent > 20 do table.remove(recent, 1) end
    end
  end
  lastFrame, lastMem, tracked = now, Perf.on and collectgarbage("count") or nil, 0
  -- Nothing should be on the stack between frames; an error mid-call leaves it dirty.
  for i = depth, 1, -1 do stack[i] = nil end
  depth = 0
end)

function Perf.Enable(on)
  if on then WrapModules() end
  Perf.on = on
  lastFrame = nil
  ns.Print("Profiler %s.%s", on and "on" or "off", on and " Calls over 50 ms and frames over 1 s are reported here. /gh perf report for a summary." or "")
end

function Perf.Report()
  local list = {}
  for name, s in pairs(stats) do list[#list + 1] = { name = name, n = s.n, total = s.total, max = s.max } end
  if #list == 0 then ns.Print("No timings yet. /gh perf to turn the profiler on.") return end
  table.sort(list, function(a, b) return a.max > b.max end)
  ns.Print("Slowest single calls:")
  for i = 1, math.min(10, #list) do
    local s = list[i]
    ns.Print("  %s: %.0f ms max, %.0f ms total over %d calls", s.name, s.max, s.total, s.n)
  end
  table.sort(list, function(a, b) return a.total > b.total end)
  ns.Print("Most time overall:")
  for i = 1, math.min(10, #list) do
    local s = list[i]
    ns.Print("  %s: %.0f ms total over %d calls (%.0f ms max)", s.name, s.total, s.n, s.max)
  end
  if #recent > 0 then
    ns.Print("Recent slow events:")
    for _, msg in ipairs(recent) do ns.Print("  %s", msg) end
  end
end

function Perf.Reset()
  stats, recent = {}, {}
  ns.Print("Profiler timings cleared.")
end
