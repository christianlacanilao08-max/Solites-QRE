-- bLockerman's Minesweeper — Solver v5
-- Incremental event-driven board model + numeric exact solver w/ component cache
-- + mixed global mine-count integration + BP fallback + route-planned automation.
-- Lag overhaul: dirty-tile sync, pooled/budgeted visuals, split heartbeat, perf guard.
local Players = game:GetService("Players")
local Teams = game:GetService("Teams")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local player = Players.LocalPlayer
assert(game.GameId == 3047037061, "This script is for bLockerman's Minesweeper.")

----------------------------------------------------------------------
-- 0. Environment / state shell
----------------------------------------------------------------------
local environment = getgenv()
local resumedSettings = environment.MinesweeperESPReloadSettings
environment.MinesweeperESPReloadSettings = nil
local resumedStats = environment.MinesweeperESPReloadStats
environment.MinesweeperESPReloadStats = nil
local previous = environment.MinesweeperESP
if previous and previous.cleanup then pcall(previous.cleanup) end

local state = {
	alive = true, scans = 0, flagsPlaced = 0, tilesOpened = 0, guesses = 0,
	boardsSolved = 0, unflagged = 0,
	analytics = {solves = 0, solveMsSum = 0, solveMsMax = 0, cacheHits = 0, compCacheHits = 0,
		expectedDeaths = 0, wrongFlagsSeen = 0, startedAt = os.clock()},
}
if resumedStats then
	for k, v in pairs(resumedStats) do if type(v) == "number" then state[k] = v end end
	if type(resumedStats.analytics) == "table" then
		for k, v in pairs(resumedStats.analytics) do
			if type(v) == "number" then state.analytics[k] = v end
		end
	end
end
environment.MinesweeperESP = state

local overlay = Instance.new("Folder")
overlay.Name = "MinesweeperMarkers"
overlay.Parent = workspace

local window, settings, renderConn, keyConn
local drawingLib
pcall(function() drawingLib = Drawing end)

local setTextSafe
local notify

function state.cleanup()
	if not state.alive then return end
	state.alive = false
	if state.frozenRoot then pcall(function() state.frozenRoot.Anchored = false end) end
	if renderConn then pcall(function() renderConn:Disconnect() end) end
	if keyConn then pcall(function() keyConn:Disconnect() end) end
	if state.board then pcall(function() state.board:destroy() end) end
	if state.restoreTints then pcall(state.restoreTints) end
	if state.restoreCamera then pcall(state.restoreCamera) end
	if state.mm then
		for _, o in pairs(state.mm.objects) do
			pcall(function() o.sq:Remove() end)
			if o.txt then pcall(function() o.txt:Remove() end) end
		end
		pcall(function() state.mm.player:Remove() end)
		pcall(function() state.mm.target:Remove() end)
		if state.mm.legend then pcall(function() state.mm.legend:Remove() end) end
		state.mm = nil
	end
	if state.inspectorText then pcall(function() state.inspectorText:Remove() end); state.inspectorText = nil end
	if settings then
		environment.MinesweeperESPReloadSettings = settings
		environment.MinesweeperESPReloadStats = {
			flagsPlaced = state.flagsPlaced, tilesOpened = state.tilesOpened,
			guesses = state.guesses, boardsSolved = state.boardsSolved, unflagged = state.unflagged,
			analytics = state.analytics,
		}
	end
	overlay:Destroy()
	if window and not window.unloaded then pcall(function() window:Unload() end) end
	if environment.MinesweeperESP == state then environment.MinesweeperESP = nil end
end
if STATE then STATE.onCleanup(state.cleanup) end

local ok, rayfield = pcall(function()
	local compile = assert(loadstring(game:HttpGet("https://sirius.menu/gen2")))
	return compile()
end)
if not ok then
	state.cleanup()
	error(tostring(rayfield))
end
window = rayfield:CreateWindow({name = "Supjew Hub", subtitle = "Minesweeper v5", sidebarLayout = true})
local boardTab = window:CreateTab({name = "Board"})
local solverTab = window:CreateTab({name = "Solver"})
local autoTab = window:CreateTab({name = "Automation"})
local visualTab = window:CreateTab({name = "Visuals"})
local extraTab = window:CreateTab({name = "Extras"})

settings = {
	-- core
	safe = true, bomb = true, half = true, suggest = true, espMaster = true,
	auto = false, radius = 20, delayMs = 100, flagBurst = 1, flagThreshold = 100,
	labels = false, labelRange = 45, labelAll = false, heatmap = false, wrongflag = true, conflict = true,
	trustFlags = true, mines = 0, solveMs = 60, maxComp = 80, seaGuess = true, smartGuess = true,
	deepSolve = false, mixedGlobal = true,
	autoOpen = false, teleport = false, openDelay = 250, autoGuess = false, maxGuessRisk = 40,
	freeze = false, guessCooldown = 2, safeWalk = true, autoUnflag = false, noGuess = false,
	guessConfirm = false, guessStrategy = 1, routePlan = true,
	pulse = true, beam = true, clueAudit = false, clueRemain = false, espFade = false, fadeRange = 60,
	minimap = false, minimapScale = 8, pairEsp = true,
	-- v5
	espMode = 1, theme = 1, preset = 2, perfGuard = true, markerBudget = 600, labelBudget = 120,
	keybinds = true, inspector = false, topDown = false, topDownHeight = 90,
	autoNewGame = false, antiAfk = false,
}
local settingKeys = {}
for key in pairs(settings) do table.insert(settingKeys, key) end
if resumedSettings then
	for _, key in ipairs(settingKeys) do
		if resumedSettings[key] ~= nil then settings[key] = resumedSettings[key] end
	end
end
state.settings = settings
local solveEpoch = 0
local function bump() solveEpoch += 1 end

----------------------------------------------------------------------
-- 1. Utilities / themes
----------------------------------------------------------------------
local themes = {
	{ -- Classic
		safe = Color3.fromRGB(64, 236, 117), bomb = Color3.fromRGB(255, 70, 85),
		half = Color3.fromRGB(255, 208, 66), suggest = Color3.fromRGB(79, 180, 255),
		wrong = Color3.fromRGB(236, 64, 236), conflict = Color3.fromRGB(255, 140, 40),
		ok = Color3.fromRGB(90, 200, 120), over = Color3.fromRGB(255, 90, 90),
	},
	{ -- Neon
		safe = Color3.fromRGB(0, 255, 170), bomb = Color3.fromRGB(255, 40, 120),
		half = Color3.fromRGB(255, 255, 0), suggest = Color3.fromRGB(0, 200, 255),
		wrong = Color3.fromRGB(255, 0, 255), conflict = Color3.fromRGB(255, 120, 0),
		ok = Color3.fromRGB(0, 255, 120), over = Color3.fromRGB(255, 60, 60),
	},
	{ -- Pastel
		safe = Color3.fromRGB(150, 230, 170), bomb = Color3.fromRGB(240, 150, 160),
		half = Color3.fromRGB(240, 220, 150), suggest = Color3.fromRGB(150, 200, 240),
		wrong = Color3.fromRGB(220, 160, 220), conflict = Color3.fromRGB(240, 190, 140),
		ok = Color3.fromRGB(170, 220, 180), over = Color3.fromRGB(240, 160, 160),
	},
	{ -- Colorblind (blue/orange)
		safe = Color3.fromRGB(60, 180, 255), bomb = Color3.fromRGB(255, 140, 0),
		half = Color3.fromRGB(230, 230, 90), suggest = Color3.fromRGB(120, 220, 255),
		wrong = Color3.fromRGB(200, 120, 255), conflict = Color3.fromRGB(255, 90, 0),
		ok = Color3.fromRGB(100, 200, 255), over = Color3.fromRGB(255, 110, 40),
	},
}
local themeNames = {"Classic", "Neon", "Pastel", "Colorblind"}
local colors = themes[settings.theme] or themes[1]
local function applyTheme()
	colors = themes[settings.theme] or themes[1]
	bump()
end
local function riskColor(p)
	if p <= 0.5 then return colors.safe:Lerp(colors.half, p * 2) end
	return colors.half:Lerp(colors.bomb, (p - 0.5) * 2)
end

setTextSafe = function(element, message)
	if element and element.text ~= message then pcall(function() element:Set(message) end) end
end
local notifyUntil, notifyMsg = 0, nil
notify = function(msg)
	notifyMsg, notifyUntil = msg, os.clock() + 3
end

local function toggle(tab, key, name, forget, onChange)
	tab:CreateToggle({name = name, value = settings[key], forgetState = forget or nil, callback = function(v)
		settings[key] = v
		if onChange then onChange(v) end
	end})
end
local function slider(tab, key, name, range, inc, suffix, onChange)
	tab:CreateSlider({name = name, range = range, increment = inc, value = settings[key], suffix = suffix,
		callback = function(v)
			settings[key] = v
			if onChange then onChange(v) end
		end})
end
-- cycle button (no dropdown API assumed): button + live value text
local function cycle(tab, key, name, options, onChange)
	local label = tab:CreateText({name = name, text = tostring(options[settings[key]] or options[1])})
	tab:CreateButton({name = name .. " ▶", callback = function()
		settings[key] = (settings[key] % #options) + 1
		setTextSafe(label, tostring(options[settings[key]]))
		if onChange then onChange(settings[key]) end
		bump()
	end})
	return label
end

----------------------------------------------------------------------
-- 2. Solver (numeric ids, component cache, mixed global)
----------------------------------------------------------------------
local Solver = {}
do
	local function normalize(arr)
		local mx = 0
		for i = 1, #arr do if arr[i] > mx then mx = arr[i] end end
		if mx > 0 and (mx > 1e80 or mx < 1e-80) then
			local inv = 1 / mx
			for i = 1, #arr do arr[i] *= inv end
		end
		return arr
	end
	local function distAt(d, k)
		local i = k - d.off + 1
		if i < 1 or i > #d.arr then return 0 end
		return d.arr[i]
	end
	local function distConv(a, b, cap)
		local off = a.off + b.off
		if off > cap then return nil end
		local maxLen = math.min(#a.arr + #b.arr - 1, cap - off + 1)
		if maxLen < 1 then return nil end
		local out = {}
		for i = 1, #a.arr do
			local av = a.arr[i]
			if av ~= 0 then
				local jmax = math.min(#b.arr, maxLen - i + 1)
				for j = 1, jmax do
					local idx = i + j - 1
					out[idx] = (out[idx] or 0) + av * b.arr[j]
				end
			end
		end
		for i = 1, maxLen do out[i] = out[i] or 0 end
		return {off = off, arr = normalize(out)}
	end
	local function binomialDist(n, lo, hi)
		lo, hi = math.max(0, lo), math.min(n, hi)
		if lo > hi then return nil end
		local c = 1
		for i = 1, lo do c = c * (n - i + 1) / i end
		local out = {}
		for k = lo, hi do
			out[k - lo + 1] = c
			c = c * (n - k) / (k + 1)
			if c > 1e200 then
				for i = 1, #out do out[i] *= 1e-200 end
				c *= 1e-200
			end
		end
		return {off = lo, arr = normalize(out)}
	end
	-- weighted binomial pmf (for large approx components)
	local function binomPmf(n, p, lo, hi)
		p = math.clamp(p, 1e-6, 1 - 1e-6)
		lo, hi = math.max(0, lo), math.min(n, hi)
		if lo > hi then return nil end
		local logp, logq = math.log(p), math.log(1 - p)
		local logv = n * logq
		for i = 1, lo do logv += math.log((n - i + 1) / i) + logp - logq end
		local v = math.exp(logv)
		local out = {}
		for k = lo, hi do
			out[k - lo + 1] = v
			v *= (n - k) / (k + 1) * p / (1 - p)
		end
		return {off = lo, arr = normalize(out)}
	end
	local function poissonBinomial(ps, capLen)
		local dp, n = {1}, 0
		for _, p in ipairs(ps) do
			local q = 1 - p
			local nd = {}
			for k = 0, n do
				local v = dp[k + 1] or 0
				nd[k + 1] = (nd[k + 1] or 0) + v * q
				nd[k + 2] = (nd[k + 2] or 0) + v * p
			end
			n += 1
			dp = nd
			if capLen and #dp > capLen then
				local extra = 0
				for i = capLen + 1, #dp do extra += dp[i]; dp[i] = nil end
				dp[capLen] = (dp[capLen] or 0) + extra
				n = capLen - 1
			end
		end
		return {off = 0, arr = normalize(dp)}
	end
	local IDENTITY = {off = 0, arr = {1}}

	-- component-level LRU cache (survives across solves; cleared on layout rebuild)
	local compCache, compOrder = {}, {}
	local CACHE_CAP = 240
	function Solver.clearCache()
		table.clear(compCache); table.clear(compOrder)
	end
	local function cacheGet(key)
		local v = compCache[key]
		if v then v.tick = os.clock() end
		return v
	end
	local function cachePut(key, v)
		if compCache[key] then return end
		v.tick = os.clock()
		compCache[key] = v
		table.insert(compOrder, key)
		if #compOrder > CACHE_CAP then
			local oldestKey, oldestTick
			for _, k in ipairs(compOrder) do
				local e = compCache[k]
				if e and (not oldestTick or e.tick < oldestTick) then oldestKey, oldestTick = k, e.tick end
			end
			if oldestKey then
				compCache[oldestKey] = nil
				for i, k in ipairs(compOrder) do
					if k == oldestKey then table.remove(compOrder, i); break end
				end
			end
		end
	end

	function Solver.solve(input)
		local t0 = os.clock()
		local deadline = t0 + (input.timeMs or 60) / 1000
		local clues = input.clues
		local known, probs, estimated = {}, {}, {}
		local conflicts = {}
		local stats = {nodes = 0, solutions = 0, components = 0, approx = 0, derived = 0, rounds = 0,
			groups = 0, bp = 0, globalUsed = false, globalMixed = false, mineMismatch = false, compCacheHits = 0}
		local nodeBudget = input.nodeBudget or 260000
		local function fail(sources)
			for s in pairs(sources) do conflicts[s] = true end
			stats.ms = (os.clock() - t0) * 1000
			return {ok = false, probs = {}, estimated = {}, conflicts = conflicts, stats = stats, pairs = {}}
		end
		if input.forced then
			for id, v in pairs(input.forced) do known[id] = v end
		end
		local pool, poolByKey = {}, {}
		local function addConstraint(list, need, sources)
			if #list == 0 then
				if need ~= 0 then return false, sources end
				return true
			end
			local key = table.concat(list, ",")
			local existing = poolByKey[key]
			if existing then
				if existing.need ~= need then
					local merged = {}
					for s in pairs(existing.sources) do merged[s] = true end
					for s in pairs(sources) do merged[s] = true end
					return false, merged
				end
				return true
			end
			local set = {}
			for _, id in ipairs(list) do set[id] = true end
			local c = {list = list, set = set, n = #list, need = need, sources = sources}
			poolByKey[key] = c
			table.insert(pool, c)
			return true
		end
		for index, clue in ipairs(clues) do
			local list = table.clone(clue.ids)
			table.sort(list)
			local okc, bad = addConstraint(list, clue.count, {[index] = true})
			if not okc then return fail(bad) end
		end
		local originalCount = #pool

		-- fixpoint: trivial assignments + subset/overlap derivations (deadline-aware)
		local changed, rounds = true, 0
		while changed and rounds < 40 do
			changed = false
			rounds += 1
			stats.rounds = rounds
			local residuals, byTile = {}, {}
			local assigned = false
			for _, c in ipairs(pool) do
				local need, list, set = c.need, {}, {}
				for _, id in ipairs(c.list) do
					local k = known[id]
					if k == nil then
						table.insert(list, id)
						set[id] = true
					else
						need -= k
					end
				end
				local n = #list
				if need < 0 or need > n then return fail(c.sources) end
				if n > 0 then
					if need == 0 or need == n then
						local v = if need == 0 then 0 else 1
						for _, id in ipairs(list) do known[id] = v end
						assigned = true
					else
						local r = {list = list, set = set, n = n, need = need, sources = c.sources}
						table.insert(residuals, r)
						for _, id in ipairs(list) do
							byTile[id] = byTile[id] or {}
							table.insert(byTile[id], r)
						end
					end
				end
			end
			if assigned then changed = true; continue end
			if os.clock() >= deadline then break end
			local scanCount = 0
			for _, small in ipairs(residuals) do
				scanCount += 1
				if scanCount % 64 == 0 and os.clock() >= deadline then break end
				local candidates, seenC = {}, {}
				for _, id in ipairs(small.list) do
					for _, large in ipairs(byTile[id]) do
						if large ~= small and large.n >= small.n and not seenC[large] then
							seenC[large] = true
							table.insert(candidates, large)
						end
					end
				end
				for _, large in ipairs(candidates) do
					local inter, t = {}, 0
					for _, id in ipairs(small.list) do
						if large.set[id] then inter[id] = true; t += 1 end
					end
					if t == 0 then continue end
					local a, b = small.n - t, large.n - t
					local lo = math.max(0, small.need - a, large.need - b)
					local hi = math.min(small.need, large.need, t)
					local merged = {}
					for s in pairs(small.sources) do merged[s] = true end
					for s in pairs(large.sources) do merged[s] = true end
					if lo > hi then return fail(merged) end
					if lo == hi then
						local derived = {}
						if t < small.n and t < large.n then
							local l = {}
							for _, id in ipairs(small.list) do if inter[id] then table.insert(l, id) end end
							table.insert(derived, {l, lo})
						end
						if a > 0 then
							local l = {}
							for _, id in ipairs(small.list) do if not inter[id] then table.insert(l, id) end end
							table.insert(derived, {l, small.need - lo})
						end
						if b > 0 then
							local l = {}
							for _, id in ipairs(large.list) do if not inter[id] then table.insert(l, id) end end
							table.insert(derived, {l, large.need - lo})
						end
						for _, d in ipairs(derived) do
							local l, need = d[1], d[2]
							if need < 0 or need > #l then return fail(merged) end
							if #l <= 24 and #pool < 3000 then
								table.sort(l)
								local before = #pool
								local okc, bad = addConstraint(l, need, merged)
								if not okc then return fail(bad) end
								if #pool > before then changed = true end
							end
						end
					end
				end
				if os.clock() >= deadline then break end
			end
		end
		stats.derived = #pool - originalCount
		for id, v in pairs(known) do probs[id] = v end

		-- residual edges
		local edges, frontier = {}, {}
		for _, c in ipairs(pool) do
			local ids, need = {}, c.need
			for _, id in ipairs(c.list) do
				if known[id] == nil then table.insert(ids, id) else need -= known[id] end
			end
			if #ids > 0 and need > 0 and need < #ids then
				local edge = {ids = ids, need = need, used = 0, left = #ids, idx = #edges + 1, sources = c.sources}
				table.insert(edges, edge)
				for _, id in ipairs(ids) do
					frontier[id] = frontier[id] or {}
					table.insert(frontier[id], edge)
				end
			end
		end
		-- components
		local visited, components = {}, {}
		for first in pairs(frontier) do
			if visited[first] then continue end
			local ids, seenEdges = {first}, {}
			visited[first] = true
			local cursor = 1
			while cursor <= #ids do
				for _, edge in ipairs(frontier[ids[cursor]]) do
					if not seenEdges[edge] then
						seenEdges[edge] = true
						for _, id in ipairs(edge.ids) do
							if not visited[id] then
								visited[id] = true
								table.insert(ids, id)
							end
						end
					end
				end
				cursor += 1
			end
			table.sort(ids)
			table.insert(components, ids)
		end
		table.sort(components, function(x, y) return #x < #y end)
		stats.components = #components

		local function localDensity(ids)
			for _, id in ipairs(ids) do
				local sum, n = 0, 0
				for _, edge in ipairs(frontier[id]) do
					sum += edge.need / edge.left
					n += 1
				end
				probs[id] = math.clamp(if n > 0 then sum / n else 0.5, 0.03, 0.97)
				estimated[id] = true
			end
		end
		local function bpEstimate(ids, prior)
			prior = prior or 0.5
			local eset, elist = {}, {}
			for _, id in ipairs(ids) do
				for _, e in ipairs(frontier[id]) do
					if not eset[e] then eset[e] = true; table.insert(elist, e) end
				end
			end
			local inc = {}
			for _, id in ipairs(ids) do inc[id] = {} end
			for _, e in ipairs(elist) do
				for _, id in ipairs(e.ids) do
					if inc[id] then table.insert(inc[id], e) end
				end
			end
			local fv, vf = {}, {}
			for _, e in ipairs(elist) do
				fv[e] = {}
				for _, id in ipairs(e.ids) do fv[e][id] = {0.5, 0.5} end
			end
			for _, id in ipairs(ids) do
				vf[id] = {}
				for _, e in ipairs(inc[id]) do vf[id][e] = {prior, 1 - prior} end
			end
			for _ = 1, 32 do
				if os.clock() >= deadline then break end
				local newfv = {}
				for _, e in ipairs(elist) do
					local need = e.need
					newfv[e] = {}
					for _, target in ipairs(e.ids) do
						local dp = {1}
						for k = 1, need do dp[k + 1] = 0 end
						for _, j in ipairs(e.ids) do
							if j == target then continue end
							local m = vf[j][e]
							local m0, m1 = m[1], m[2]
							local nd = {}
							for k = 1, need + 1 do nd[k] = 0 end
							for k = 0, need do
								local v = dp[k + 1]
								if v ~= 0 then
									nd[k + 1] += v * m0
									if k + 1 <= need then nd[k + 2] += v * m1 end
								end
							end
							dp = nd
						end
						local m0 = dp[need + 1] or 0
						local m1 = if need >= 1 then (dp[need] or 0) else 0
						local s = m0 + m1
						newfv[e][target] = if s > 1e-12 then {m0 / s, m1 / s} else {0.5, 0.5}
					end
				end
				local maxdiff = 0
				for _, e in ipairs(elist) do
					for _, id in ipairs(e.ids) do
						local old, n = fv[e][id], newfv[e][id]
						local d0 = 0.5 * old[1] + 0.5 * n[1]
						local d1 = 0.5 * old[2] + 0.5 * n[2]
						local ds = d0 + d1
						if ds > 1e-12 then d0, d1 = d0 / ds, d1 / ds else d0, d1 = 0.5, 0.5 end
						local diff = math.abs(d0 - old[1])
						if diff > maxdiff then maxdiff = diff end
						fv[e][id] = {d0, d1}
					end
				end
				for _, id in ipairs(ids) do
					local es = inc[id]
					for _, ei in ipairs(es) do
						local q0, q1 = prior, 1 - prior
						for _, ej in ipairs(es) do
							if ej == ei then continue end
							local m = fv[ej][id]
							q0 *= m[1]; q1 *= m[2]
						end
						local s = q0 + q1
						vf[id][ei] = if s > 1e-12 then {q0 / s, q1 / s} else {0.5, 0.5}
					end
				end
				if maxdiff < 1e-5 then break end
			end
			local out = {}
			for _, id in ipairs(ids) do
				local p0, p1 = prior, 1 - prior
				for _, e in ipairs(inc[id]) do
					local m = fv[e][id]
					p0 *= m[1]; p1 *= m[2]
				end
				local s = p0 + p1
				local p = if s > 1e-12 then p1 / s else 0.5
				if p ~= p then return nil end
				out[id] = math.clamp(p, 0.02, 0.98)
			end
			return out
		end

		local compData, groupPairs = {}, {}
		for _, ids in ipairs(components) do
			-- component cache key from residual constraints
			local pieces = {}
			local eset = {}
			for _, id in ipairs(ids) do
				for _, e in ipairs(frontier[id]) do
					if not eset[e] then
						eset[e] = true
						table.insert(pieces, e.need .. ":" .. table.concat(e.ids, ","))
					end
				end
			end
			table.sort(pieces)
			local cacheKey = table.concat(pieces, "|")
			local cached = cacheGet(cacheKey)
			if cached then
				stats.compCacheHits += 1
				for id, p in pairs(cached.probs) do probs[id] = p end
				for id in pairs(cached.estimated) do estimated[id] = true end
				for _, pr in ipairs(cached.pairs) do table.insert(groupPairs, pr) end
				table.insert(compData, {ids = ids, hist = cached.hist, joint = cached.joint,
					minK = cached.minK, maxK = cached.maxK, approx = false})
				continue
			end

			if #ids > (input.maxComponent or 80) or nodeBudget <= 0 or os.clock() >= deadline then
				stats.approx += 1
				local bp = bpEstimate(ids, input.prior)
				local approxProbs = {}
				if bp then
					for id, p in pairs(bp) do probs[id] = p; estimated[id] = true; approxProbs[id] = p end
					stats.bp += 1
				else
					localDensity(ids)
					for _, id in ipairs(ids) do approxProbs[id] = probs[id] end
				end
				-- approximate histogram for mixed global integration
				if input.mixedGlobal ~= false then
					local ps, mean, var = {}, 0, 0
					for _, id in ipairs(ids) do
						local p = approxProbs[id] or 0.5
						table.insert(ps, p); mean += p; var += p * (1 - p)
					end
					local dist
					if #ps <= 256 then
						dist = poissonBinomial(ps, 512)
					else
						local sd = math.sqrt(math.max(var, 1e-6))
						dist = binomPmf(#ps, mean / #ps,
							math.max(0, math.floor(mean - 4 * sd)),
							math.min(#ps, math.ceil(mean + 4 * sd)))
					end
					if dist then
						local hist, minK, maxK = {}, nil, nil
						for i, v in ipairs(dist.arr) do
							local k = dist.off + i - 1
							if v > 0 then
								hist[k] = v
								if not minK then minK = k end
								maxK = k
							end
						end
						if minK then
							local joint = {}
							for _, id in ipairs(ids) do
								local p = approxProbs[id] or 0.5
								local j = {}
								for k, w in pairs(hist) do j[k] = w * p end
								joint[id] = j
							end
							table.insert(compData, {ids = ids, hist = hist, joint = joint,
								minK = minK, maxK = maxK, approx = true})
						end
					end
				end
				continue
			end

			-- symmetry groups
			local groupMap, groups = {}, {}
			for _, id in ipairs(ids) do
				local sig = {}
				for _, e in ipairs(frontier[id]) do table.insert(sig, e.idx) end
				table.sort(sig)
				local key = table.concat(sig, ",")
				local g = groupMap[key]
				if not g then
					g = {ids = {}, edges = {}, size = 0, comb = {}}
					local es = {}
					for _, e in ipairs(frontier[id]) do
						if not es[e] then es[e] = true; table.insert(g.edges, e) end
					end
					groupMap[key] = g
					table.insert(groups, g)
				end
				table.insert(g.ids, id)
			end
			for _, g in ipairs(groups) do
				g.size = #g.ids
				local c = 1
				g.comb[1] = 1
				for k = 1, g.size do
					c = c * (g.size - k + 1) / k
					g.comb[k + 1] = c
				end
			end
			local tileGroup = {}
			for gi, g in ipairs(groups) do
				for _, id in ipairs(g.ids) do tileGroup[id] = gi end
			end
			stats.groups += #groups
			-- greedy order
			local linked, used, order = {}, {}, {}
			for _ = 1, #groups do
				local best, bestScore
				for gi, g in ipairs(groups) do
					if used[gi] then continue end
					local score = (linked[gi] or 0) * 1000 + #g.edges * 10 - g.size
					if not bestScore or score > bestScore then best, bestScore = gi, score end
				end
				used[best] = true
				table.insert(order, best)
				for _, e in ipairs(groups[best].edges) do
					for _, id in ipairs(e.ids) do
						local gj = tileGroup[id]
						if not used[gj] then linked[gj] = (linked[gj] or 0) + 1 end
					end
				end
			end
			local assign, trail = {}, {}
			local currentMines, totalW, nodes = 0, 0, 0
			local hist, joint = {}, {}
			local aborted = false
			local compBudget = math.min(140000, nodeBudget)
			local function undo(mark)
				for i = #trail, mark + 1, -1 do
					local t = trail[i]
					local gi, k = t[1], t[2]
					assign[gi] = nil
					currentMines -= k
					for _, e in ipairs(groups[gi].edges) do
						e.used -= k
						e.left += groups[gi].size
					end
					trail[i] = nil
				end
			end
			local function place(gi, k, queue)
				local g = groups[gi]
				assign[gi] = k
				currentMines += k
				table.insert(trail, {gi, k})
				local okp = true
				for _, e in ipairs(g.edges) do
					e.used += k
					e.left -= g.size
					if e.used > e.need or e.used + e.left < e.need then okp = false end
					if okp and e.left > 0 then
						local force
						if e.used == e.need then force = 0
						elseif e.used + e.left == e.need then force = 1 end
						if force ~= nil then
							local seen = {}
							for _, id in ipairs(e.ids) do
								local gj = tileGroup[id]
								if assign[gj] == nil and not seen[gj] then
									seen[gj] = true
									table.insert(queue, {gj, if force == 0 then 0 else groups[gj].size})
								end
							end
						end
					end
				end
				return okp
			end
			local function assignDeep(gi, k)
				local queue, head = {{gi, k}}, 1
				while head <= #queue do
					local item = queue[head]
					head += 1
					local gj, kk = item[1], item[2]
					if assign[gj] ~= nil then
						if assign[gj] ~= kk then return false end
					elseif not place(gj, kk, queue) then
						return false
					end
				end
				return true
			end
			local function dfs(w)
				if aborted then return end
				nodes += 1
				if nodes > compBudget then aborted = true; return end
				if nodes % 256 == 0 and os.clock() >= deadline then aborted = true; return end
				if #trail == #groups then
					local k = currentMines
					hist[k] = (hist[k] or 0) + w
					totalW += w
					for gi, gv in pairs(assign) do
						if gv > 0 then
							local j = joint[gi]
							if not j then j = {}; joint[gi] = j end
							j[k] = (j[k] or 0) + w * gv / groups[gi].size
						end
					end
					return
				end
				local gi
				for _, cand in ipairs(order) do
					if assign[cand] == nil then gi = cand; break end
				end
				local g = groups[gi]
				local lo, hi = 0, g.size
				for _, e in ipairs(g.edges) do
					local l = e.need - e.used - (e.left - g.size)
					if l > lo then lo = l end
					local h = e.need - e.used
					if h < hi then hi = h end
				end
				if lo < 0 then lo = 0 end
				if hi > g.size then hi = g.size end
				local mark = #trail
				for k = lo, hi do
					if assignDeep(gi, k) then dfs(w * g.comb[k + 1]) end
					undo(mark)
					if aborted then return end
				end
			end
			dfs(1)
			nodeBudget -= nodes
			stats.nodes += nodes
			stats.solutions += totalW
			if totalW == 0 and not aborted then
				local sources = {}
				for _, id in ipairs(ids) do
					for _, e in ipairs(frontier[id]) do
						for s in pairs(e.sources) do sources[s] = true end
					end
				end
				return fail(sources)
			end
			if aborted or totalW == 0 then
				stats.approx += 1
				local bp = bpEstimate(ids, input.prior)
				if bp then
					for id, p in pairs(bp) do probs[id] = p; estimated[id] = true end
					stats.bp += 1
				else
					localDensity(ids)
				end
			else
				local minK, maxK
				for k in pairs(hist) do
					if not minK or k < minK then minK = k end
					if not maxK or k > maxK then maxK = k end
				end
				local tileJoint, compProbs, compPairs = {}, {}, {}
				for gi, g in ipairs(groups) do
					local j = joint[gi] or {}
					local sum = 0
					for _, v in pairs(j) do sum += v end
					for _, id in ipairs(g.ids) do
						local p = sum / totalW
						probs[id] = p
						compProbs[id] = p
						tileJoint[id] = j
					end
					-- group-based 50/50: size-2 group always exactly 1 mine
					if g.size == 2 then
						local onlyOne = true
						for k in pairs(j) do if k ~= 1 then onlyOne = false; break end end
						if onlyOne and j[1] and math.abs(sum / totalW - 0.5) < 1e-9 then
							table.insert(compPairs, {g.ids[1], g.ids[2]})
							table.insert(groupPairs, {g.ids[1], g.ids[2]})
						end
					end
				end
				table.insert(compData, {ids = ids, hist = hist, joint = tileJoint, minK = minK, maxK = maxK, approx = false})
				cachePut(cacheKey, {probs = compProbs, estimated = {}, hist = hist, joint = tileJoint,
					minK = minK, maxK = maxK, pairs = compPairs})
			end
		end

		-- sea + global mine-count integration (exact + mixed)
		local unknownLeft, seaIds = {}, {}
		for _, id in ipairs(input.allIds) do
			if known[id] == nil then
				table.insert(unknownLeft, id)
				if not frontier[id] then table.insert(seaIds, id) end
			end
		end
		local totalMines = input.totalMines
		local seaRisk
		if totalMines then
			local baseMines = 0
			for _, v in pairs(known) do if v == 1 then baseMines += 1 end end
			local M = totalMines - baseMines
			if M < 0 or M > #unknownLeft then
				stats.mineMismatch = true
			elseif M == 0 then
				for _, id in ipairs(unknownLeft) do probs[id] = 0; estimated[id] = nil end
				stats.globalUsed = true
			elseif M == #unknownLeft then
				for _, id in ipairs(unknownLeft) do probs[id] = 1; estimated[id] = nil end
				stats.globalUsed = true
			elseif (#compData > 0 or #seaIds > 0) and (stats.approx == 0 or input.mixedGlobal ~= false) then
				local anyApprox = false
				local dists = {}
				local sumMin, sumMax = 0, 0
				for i, c in ipairs(compData) do
					local arr = {}
					for k = c.minK, c.maxK do arr[k - c.minK + 1] = c.hist[k] or 0 end
					dists[i] = {off = c.minK, arr = normalize(arr)}
					sumMin += c.minK
					sumMax += c.maxK
					if c.approx then anyApprox = true end
				end
				local S = #seaIds
				local jlo, jhi = math.max(0, M - sumMax), math.min(S, M - sumMin)
				local seaDist = if S == 0 then IDENTITY else binomialDist(S, jlo, jhi)
				if seaDist and (S > 0 or (M >= sumMin and M <= sumMax)) then
					local count = #dists
					local prefix, suffix = {[0] = IDENTITY}, {[count + 1] = IDENTITY}
					local feasible = true
					for i = 1, count do
						prefix[i] = distConv(prefix[i - 1], dists[i], M)
						if not prefix[i] then feasible = false; break end
					end
					if feasible then
						for i = count, 1, -1 do
							suffix[i] = distConv(suffix[i + 1], dists[i], M)
							if not suffix[i] then feasible = false; break end
						end
					end
					if feasible then
						local allComps = prefix[count]
						for i, c in ipairs(compData) do
							local others = distConv(prefix[i - 1], suffix[i + 1], M)
							local withSea = others and (if S == 0 then others else distConv(others, seaDist, M))
							if withSea then
								for _, id in ipairs(c.ids) do
									local num, den = 0, 0
									local j = c.joint[id]
									for k = c.minK, c.maxK do
										local w = distAt(withSea, M - k)
										den += (c.hist[k] or 0) * w
										if j and j[k] then num += j[k] * w end
									end
									if den > 0 then
										probs[id] = num / den
										if not c.approx then estimated[id] = nil end
									end
								end
							end
						end
						if S > 0 then
							local num, den = 0, 0
							for j = jlo, jhi do
								local w = distAt(seaDist, j) * distAt(allComps, M - j)
								den += w
								num += (j / S) * w
							end
							if den > 0 then
								seaRisk = num / den
								for _, id in ipairs(seaIds) do
									probs[id] = seaRisk
									if anyApprox then estimated[id] = true else estimated[id] = nil end
								end
							end
						end
						stats.globalUsed = true
						stats.globalMixed = anyApprox
					end
				end
			end
		end
		if not stats.globalUsed and #seaIds > 0 then
			local sr
			if totalMines and not stats.mineMismatch then
				local baseMines = 0
				for _, v in pairs(known) do if v == 1 then baseMines += 1 end end
				local frontierExpect = 0
				for id in pairs(frontier) do frontierExpect += (probs[id] or 0) end
				sr = math.clamp((totalMines - baseMines - frontierExpect) / #seaIds, 0.01, 0.99)
			elseif input.estimateSea then
				local sum, n = 0, 0
				for id in pairs(frontier) do
					if probs[id] and not estimated[id] then sum += probs[id]; n += 1 end
				end
				if n > 0 then sr = math.clamp(sum / n, 0.02, 0.98) end
			end
			if sr then
				seaRisk = sr
				for _, id in ipairs(seaIds) do probs[id] = sr; estimated[id] = true end
				stats.seaEstimated = true
			end
		end

		-- 50/50 pairs: constraint-based + group-based
		local pairs5050, seenPair = {}, {}
		local function addPair(a, b)
			if a > b then a, b = b, a end
			local key = a .. "|" .. b
			if seenPair[key] then return end
			if known[a] == nil and known[b] == nil
				and probs[a] and probs[b]
				and math.abs(probs[a] - 0.5) < 1e-9 and math.abs(probs[b] - 0.5) < 1e-9
				and not estimated[a] and not estimated[b] then
				seenPair[key] = true
				table.insert(pairs5050, {a, b})
			end
		end
		for _, c in ipairs(pool) do
			if c.n == 2 and c.need == 1 then addPair(c.list[1], c.list[2]) end
		end
		for _, pr in ipairs(groupPairs) do addPair(pr[1], pr[2]) end

		stats.ms = (os.clock() - t0) * 1000
		stats.seaRisk = seaRisk
		return {ok = true, probs = probs, estimated = estimated, conflicts = {}, stats = stats, pairs = pairs5050}
	end
end

----------------------------------------------------------------------
-- 3. Incremental board model
----------------------------------------------------------------------
local function readTile(part)
	local gui = part:FindFirstChild("NumberGui")
	if not gui then
		return nil, part:FindFirstChildWhichIsA("Model") ~= nil, false
	end
	local label = gui:FindFirstChild("TextLabel")
	if not label or not label:IsA("TextLabel") then return nil, true, false end
	local value = label.Text
	if value == "X" then return nil, false, true end
	if value == "" then return 0, false, false end
	local clue = tonumber(value)
	if clue and clue >= 0 and clue <= 8 and clue % 1 == 0 then return clue, false, false end
	return nil, true, false
end

local Board = {}
Board.__index = Board
function Board.new(parts)
	local self = setmetatable({}, Board)
	self.parts = parts
	self.tiles = {}
	self.byPart = {}
	self.grid = nil
	self.revision = 0
	self.layoutRev = 0
	self.layoutDirty = true
	self.dirty = {}
	self.conns = {}
	self.lastResync = 0
	self.clueCacheRev = -1
	self.hiddenCacheRev = -1
	table.insert(self.conns, parts.ChildAdded:Connect(function(child)
		if child:IsA("BasePart") then self.layoutDirty = true end
	end))
	table.insert(self.conns, parts.ChildRemoved:Connect(function(child)
		if child:IsA("BasePart") then self.layoutDirty = true end
	end))
	return self
end
function Board:destroy()
	for _, c in ipairs(self.conns) do pcall(function() c:Disconnect() end) end
	table.clear(self.conns)
	for _, tile in ipairs(self.tiles) do
		if tile.conns then
			for _, c in ipairs(tile.conns) do pcall(function() c:Disconnect() end) end
		end
	end
end
function Board:markDirty(tile)
	self.dirty[tile] = true
end
function Board:wire(tile)
	local part = tile.part
	if not tile.conns then
		tile.conns = {}
		table.insert(tile.conns, part.ChildAdded:Connect(function() self:markDirty(tile) end))
		table.insert(tile.conns, part.ChildRemoved:Connect(function() self:markDirty(tile) end))
	end
	local gui = part:FindFirstChild("NumberGui")
	local label = gui and gui:FindFirstChild("TextLabel")
	if label and label:IsA("TextLabel") and tile.wiredLabel ~= label then
		tile.wiredLabel = label
		table.insert(tile.conns, label:GetPropertyChangedSignal("Text"):Connect(function()
			self:markDirty(tile)
		end))
	end
end
function Board:buildLayout()
	local parts = self.parts
	local children, sizesX, sizesZ = {}, {}, {}
	local rawMinX, rawMinZ
	for _, part in ipairs(parts:GetChildren()) do
		if not part:IsA("BasePart") then continue end
		if part.Size.X <= 0 or part.Size.Z <= 0 then continue end
		table.insert(children, part)
		table.insert(sizesX, part.Size.X)
		table.insert(sizesZ, part.Size.Z)
		local px, pz = part.Position.X, part.Position.Z
		if not rawMinX or px < rawMinX then rawMinX = px end
		if not rawMinZ or pz < rawMinZ then rawMinZ = pz end
	end
	local function median(t)
		if #t == 0 then return 1 end
		table.sort(t)
		return t[math.floor(#t / 2) + 1]
	end
	local cellX, cellZ = median(sizesX), median(sizesZ)
	if cellX <= 0 then cellX = 1 end
	if cellZ <= 0 then cellZ = 1 end
	rawMinX, rawMinZ = rawMinX or 0, rawMinZ or 0
	-- tear down old tiles
	for _, tile in ipairs(self.tiles) do
		if tile.conns then
			for _, c in ipairs(tile.conns) do pcall(function() c:Disconnect() end) end
		end
	end
	self.tiles, self.byPart = {}, {}
	local coordMap = {}
	local minX, maxX, minZ, maxZ
	for i, part in ipairs(children) do
		local x = math.round((part.Position.X - rawMinX) / cellX)
		local z = math.round((part.Position.Z - rawMinZ) / cellZ)
		local tile = {id = i, part = part, x = x, z = z, number = nil, flagged = false, mine = false,
			neighbors = {}, revealedNeighbors = 0, flaggedNeighbors = 0, hiddenNeighbors = 0}
		self.tiles[i] = tile
		self.byPart[part] = tile
		coordMap[x .. "," .. z] = tile
		if not minX or x < minX then minX = x end
		if not maxX or x > maxX then maxX = x end
		if not minZ or z < minZ then minZ = z end
		if not maxZ or z > maxZ then maxZ = z end
	end
	for _, tile in ipairs(self.tiles) do
		for dx = -1, 1 do
			for dz = -1, 1 do
				if dx ~= 0 or dz ~= 0 then
					local nb = coordMap[(tile.x + dx) .. "," .. (tile.z + dz)]
					if nb then table.insert(tile.neighbors, nb) end
				end
			end
		end
		self:wire(tile)
		self.dirty[tile] = true
	end
	self.grid = {minX = minX, maxX = maxX, minZ = minZ, maxZ = maxZ,
		rawMinX = rawMinX, rawMinZ = rawMinZ, cellX = cellX, cellZ = cellZ}
	self.layoutDirty = false
	self.layoutRev += 1
	self.revision += 1
	self.clueCacheRev = -1
	self.hiddenCacheRev = -1
	Solver.clearCache()
end
function Board:applyState(tile, number, flagged, mine)
	local oldR = if tile.number ~= nil then 1 else 0
	local oldM = if tile.flagged or tile.mine then 1 else 0
	local oldH = if tile.number == nil and not tile.mine then 1 else 0
	tile.number, tile.flagged, tile.mine = number, flagged, mine
	local newR = if number ~= nil then 1 else 0
	local newM = if flagged or mine then 1 else 0
	local newH = if number == nil and not mine then 1 else 0
	local dR, dM, dH = newR - oldR, newM - oldM, newH - oldH
	if dR ~= 0 or dM ~= 0 or dH ~= 0 then
		for _, nb in ipairs(tile.neighbors) do
			nb.revealedNeighbors += dR
			nb.flaggedNeighbors += dM
			nb.hiddenNeighbors += dH
		end
		self.revision += 1
		self.clueCacheRev = -1
		self.hiddenCacheRev = -1
	end
end
function Board:sync(forceResync)
	if self.layoutDirty then
		self:buildLayout()
	end
	local now = os.clock()
	if forceResync or now - self.lastResync > 2 then
		self.lastResync = now
		for _, tile in ipairs(self.tiles) do
			self.dirty[tile] = true
			self:wire(tile)
		end
	end
	local grid = self.grid
	for tile in pairs(self.dirty) do
		self.dirty[tile] = nil
		local part = tile.part
		if part.Parent ~= self.parts then
			self.layoutDirty = true
			continue
		end
		-- detect drift (streaming / moved boards)
		if grid then
			local ex = grid.rawMinX + tile.x * grid.cellX
			local ez = grid.rawMinZ + tile.z * grid.cellZ
			if math.abs(part.Position.X - ex) > grid.cellX * 0.6
				or math.abs(part.Position.Z - ez) > grid.cellZ * 0.6 then
				self.layoutDirty = true
			end
		end
		local number, flagged, mine = readTile(part)
		self:applyState(tile, number, flagged, mine)
	end
	if self.layoutDirty then self:buildLayout() end
end
function Board:clues()
	if self.clueCacheRev == self.revision then return self.cachedClues, self.cachedClueTiles end
	local clues, clueTiles = {}, {}
	for _, tile in ipairs(self.tiles) do
		if tile.number == nil then continue end
		local ids = {}
		for _, nb in ipairs(tile.neighbors) do
			if nb.number == nil and not nb.mine then table.insert(ids, nb.id) end
		end
		table.insert(clues, {ids = ids, count = tile.number})
		table.insert(clueTiles, tile)
	end
	self.cachedClues, self.cachedClueTiles = clues, clueTiles
	self.clueCacheRev = self.revision
	return clues, clueTiles
end
function Board:hiddenIds()
	if self.hiddenCacheRev == self.revision then return self.cachedHidden end
	local ids = {}
	for _, tile in ipairs(self.tiles) do
		if tile.number == nil and not tile.mine then table.insert(ids, tile.id) end
	end
	self.cachedHidden = ids
	self.hiddenCacheRev = self.revision
	return ids
end
function Board:cellOf(root)
	local grid = self.grid
	if not root or not grid then return nil end
	local x = math.round((root.Position.X - grid.rawMinX) / grid.cellX)
	local z = math.round((root.Position.Z - grid.rawMinZ) / grid.cellZ)
	for _, tile in ipairs(self.tiles) do
		if tile.x == x and tile.z == z then return tile end
	end
	return nil
end

----------------------------------------------------------------------
-- 4. UI
----------------------------------------------------------------------
local status = boardTab:CreateText({name = "Board status", text = "Reading the board."})
for _, option in ipairs({{"safe", "Safe ESP"}, {"bomb", "Bomb ESP"}, {"half", "50/50 ESP"}, {"suggest", "Show a guess when stuck"}}) do
	toggle(boardTab, option[1], option[2], nil, bump)
end
toggle(boardTab, "espMaster", "ESP master switch", nil, bump)
boardTab:CreateButton({name = "Copy board dump", callback = function()
	if state.buildDump and setclipboard then
		pcall(setclipboard, state.buildDump())
		notify("Board copied to clipboard.")
	end
end})
boardTab:CreateButton({name = "Copy solver JSON", callback = function()
	if state.lastExport and setclipboard then
		pcall(setclipboard, state.lastExport)
		notify("Solver JSON copied.")
	end
end})
boardTab:CreateButton({name = "Reset session stats", callback = function()
	state.flagsPlaced, state.tilesOpened, state.guesses, state.boardsSolved, state.unflagged = 0, 0, 0, 0, 0
	state.analytics = {solves = 0, solveMsSum = 0, solveMsMax = 0, cacheHits = 0, compCacheHits = 0,
		expectedDeaths = 0, wrongFlagsSeen = 0, startedAt = os.clock()}
end})
boardTab:CreateButton({name = "PANIC (stop everything)", callback = function()
	if state.panic then state.panic() end
end})
boardTab:CreateButton({name = "Unload", callback = state.cleanup})

toggle(solverTab, "trustFlags", "Trust flags as mines (auto-audited)", nil, bump)
toggle(solverTab, "seaGuess", "Estimate open-area risk for guesses", nil, bump)
toggle(solverTab, "smartGuess", "Smart guess ranking (info + exactness)", nil, bump)
toggle(solverTab, "mixedGlobal", "Mixed global count (uses BP estimates)", nil, bump)
toggle(solverTab, "deepSolve", "Deep solve (bigger budgets, slower)", nil, bump)
slider(solverTab, "mines", "Total mines (0 = auto / unknown)", {0, 999}, 1, " mines", bump)
slider(solverTab, "solveMs", "Solver time budget", {10, 250}, 5, " ms", bump)
slider(solverTab, "maxComp", "Max exact component size", {24, 160}, 4, " tiles", bump)
cycle(solverTab, "guessStrategy", "Guess strategy", {"Safest", "Most info", "Corner-first", "Sea-first"}, bump)
local solverStatus = solverTab:CreateText({name = "Solver stats", text = "Idle."})
local histText = solverTab:CreateText({name = "Risk histogram", text = "—"})
solverTab:CreateButton({name = "Re-solve now", callback = bump})
solverTab:CreateButton({name = "Clear solver cache", callback = function()
	Solver.clearCache(); bump(); notify("Solver cache cleared.")
end})

toggle(autoTab, "auto", "Auto-flag mines", true)
slider(autoTab, "radius", "Auto-flag range", {1, 31}, 1, " studs")
slider(autoTab, "delayMs", "Auto-flag delay", {50, 1000}, 10, " ms")
slider(autoTab, "flagBurst", "Flags per tick (burst)", {1, 5}, 1, "")
slider(autoTab, "flagThreshold", "Flag risk threshold", {90, 100}, 1, " %", bump)
toggle(autoTab, "autoOpen", "Auto-open safe tiles", true, function(v)
	if not v and state.frozenRoot then
		pcall(function() state.frozenRoot.Anchored = false end)
		state.frozenRoot = nil
	end
	state.walk = nil
	state.route = nil
end)
toggle(autoTab, "routePlan", "Route planner (batch safe opening)", true)
toggle(autoTab, "teleport", "Teleport mode (instant, rage)", true)
toggle(autoTab, "safeWalk", "Safe walk paths (revealed tiles only)", true)
toggle(autoTab, "freeze", "Freeze character between moves (safety)", true)
slider(autoTab, "openDelay", "Auto-open / teleport delay", {50, 1500}, 25, " ms")
toggle(autoTab, "autoGuess", "Auto-guess when stuck", true)
toggle(autoTab, "noGuess", "No-guess mode (never risk)", true)
toggle(autoTab, "guessConfirm", "Guess confirmation countdown", true)
slider(autoTab, "maxGuessRisk", "Max auto-guess risk", {5, 95}, 5, " %")
slider(autoTab, "guessCooldown", "Guess cooldown", {0.5, 10}, 0.5, " s")
toggle(autoTab, "autoUnflag", "Auto-unflag wrong flags (experimental)", true)
toggle(autoTab, "autoNewGame", "Auto new game (experimental)", true)
local autoStatus = autoTab:CreateText({name = "Automation status", text = "Off."})

cycle(visualTab, "espMode", "ESP mode", {"Adornments", "Part tint (fast)", "Minimap only"}, function()
	if state.restoreTints then state.restoreTints() end
	bump()
end)
cycle(visualTab, "theme", "Theme", themeNames, applyTheme)
cycle(visualTab, "preset", "Performance preset", {"Potato", "Balanced", "Full"}, function(v)
	if state.applyPreset then state.applyPreset(v) end
end)
toggle(visualTab, "perfGuard", "Auto performance guard", true)
slider(visualTab, "markerBudget", "Marker budget", {100, 2000}, 50, "", bump)
slider(visualTab, "labelBudget", "Label budget", {20, 400}, 10, "", bump)
toggle(visualTab, "heatmap", "Risk heatmap (all tiles)", nil, bump)
toggle(visualTab, "labels", "Probability labels", nil, bump)
toggle(visualTab, "labelAll", "Labels include 0% / 100% tiles", nil, bump)
slider(visualTab, "labelRange", "Label range", {10, 120}, 5, " studs", bump)
toggle(visualTab, "wrongflag", "Wrong-flag ESP", nil, bump)
toggle(visualTab, "conflict", "Conflicting-clue ESP", nil, bump)
toggle(visualTab, "clueAudit", "Clue satisfaction audit (green/red)", nil, bump)
toggle(visualTab, "clueRemain", "Clue-remaining labels", nil, bump)
toggle(visualTab, "pairEsp", "50/50 link beams", nil, bump)
toggle(visualTab, "pulse", "Pulse guess / route markers", nil, bump)
toggle(visualTab, "beam", "Route beam to next target", nil, bump)
toggle(visualTab, "espFade", "Distance fade", nil, bump)
slider(visualTab, "fadeRange", "Fade range", {20, 160}, 5, " studs", bump)
toggle(visualTab, "minimap", "Minimap (needs Drawing support)", nil, function(v)
	if not v and state.mm then
		for _, o in pairs(state.mm.objects) do
			pcall(function() o.sq:Remove() end)
			if o.txt then pcall(function() o.txt:Remove() end) end
		end
		pcall(function() state.mm.player:Remove() end)
		pcall(function() state.mm.target:Remove() end)
		if state.mm.legend then pcall(function() state.mm.legend:Remove() end) end
		state.mm = nil
	end
end)
slider(visualTab, "minimapScale", "Minimap tile size", {4, 16}, 1, " px")
toggle(visualTab, "inspector", "Tile inspector (hover tooltip)", nil, function(v)
	if not v and state.inspectorText then
		pcall(function() state.inspectorText:Remove() end)
		state.inspectorText = nil
	end
end)

toggle(extraTab, "keybinds", "Keybinds (F/G/H/P/M/T/R)", true)
extraTab:CreateText({name = "Keys", text = "F solve | G auto-open | H ESP | P panic | M minimap | T camera | R flag under mouse"})
toggle(extraTab, "topDown", "Top-down tactical camera", true, function(v)
	if state.setTopDown then state.setTopDown(v) end
end)
slider(extraTab, "topDownHeight", "Camera height", {40, 220}, 5, " studs")
toggle(extraTab, "antiAfk", "Anti-AFK", true)
extraTab:CreateButton({name = "Save profile", callback = function()
	if writefile then
		local okj, json = pcall(function() return HttpService:JSONEncode(settings) end)
		if okj then
			pcall(writefile, "minesweeper_v5_profile.json", json)
			notify("Profile saved.")
		end
	else
		notify("writefile unavailable.")
	end
end})
extraTab:CreateButton({name = "Load profile", callback = function()
	if readfile and isfile and isfile("minesweeper_v5_profile.json") then
		local okr, data = pcall(readfile, "minesweeper_v5_profile.json")
		if okr then
			local okj, tbl = pcall(function() return HttpService:JSONDecode(data) end)
			if okj and type(tbl) == "table" then
				for _, key in ipairs(settingKeys) do
					if tbl[key] ~= nil then settings[key] = tbl[key] end
				end
				applyTheme()
				notify("Profile loaded (re-exec to refresh UI).")
			end
		end
	else
		notify("No profile found.")
	end
end})
local analyticsText = extraTab:CreateText({name = "Analytics", text = "—"})
extraTab:CreateButton({name = "Copy analytics JSON", callback = function()
	if setclipboard then
		local okj, json = pcall(function()
			return HttpService:JSONEncode({stats = state.analytics, session = {
				flags = state.flagsPlaced, opens = state.tilesOpened, guesses = state.guesses,
				cleared = state.boardsSolved, unflagged = state.unflagged}})
		end)
		if okj then pcall(setclipboard, json); notify("Analytics copied.") end
	end
end})

state.applyPreset = function(v)
	if v == 1 then -- Potato
		settings.heatmap = false; settings.labels = false; settings.pulse = false
		settings.espFade = false; settings.minimap = false; settings.pairEsp = false
		settings.markerBudget = 200; settings.labelBudget = 30; settings.espMode = 2
	elseif v == 2 then -- Balanced
		settings.heatmap = false; settings.labels = true; settings.pulse = true
		settings.espFade = true; settings.markerBudget = 600; settings.labelBudget = 120
		settings.espMode = 1
	else -- Full
		settings.heatmap = true; settings.labels = true; settings.pulse = true
		settings.espFade = true; settings.minimap = true; settings.pairEsp = true
		settings.markerBudget = 1500; settings.labelBudget = 300; settings.espMode = 1
	end
	bump()
	notify("Preset applied (re-exec to refresh toggles).")
end

----------------------------------------------------------------------
-- 5. Board access / mine count / solve caching
----------------------------------------------------------------------
local info = ReplicatedStorage:FindFirstChild("Info")
local function detectMineCount(board)
	local names = {"Mines", "MineCount", "TotalMines", "Bombs", "BombCount"}
	for _, name in ipairs(names) do
		local v = info and info:FindFirstChild(name)
		if v and (v:IsA("IntValue") or v:IsA("NumberValue")) and v.Value > 0 then
			return math.floor(v.Value)
		end
	end
	for _, name in ipairs(names) do
		local a = board and board:GetAttribute(name)
		if type(a) == "number" and a > 0 then return math.floor(a) end
	end
	return nil
end

local cachedKey, cachedResult, cachedClueTiles, cachedClueCount
local auditKey, auditResult, lastAuditAt = nil, nil, 0
local function solveBoard(board, detected)
	local totalMines = detected or (if settings.mines > 0 then settings.mines else nil)
	local deep = settings.deepSolve
	local key = board.layoutRev .. ":" .. board.revision .. "|" .. solveEpoch .. "|" .. (totalMines or 0) .. "|" .. (deep and "D" or "N")
	if cachedKey == key then return cachedResult, cachedClueTiles, cachedClueCount, true end
	local clues, clueTiles = board:clues()
	local hiddenIds = board:hiddenIds()
	local forced
	if settings.trustFlags then
		forced = {}
		for _, tile in ipairs(board.tiles) do
			if tile.number == nil and (tile.flagged or tile.mine) then forced[tile.id] = 1 end
		end
	end
	local prior = if totalMines and #hiddenIds > 0 then math.clamp(totalMines / #hiddenIds, 0.05, 0.95) else 0.5
	local input = {clues = clues, allIds = hiddenIds, forced = forced, totalMines = totalMines,
		timeMs = settings.solveMs * (if deep then 2 else 1),
		maxComponent = math.floor(settings.maxComp * (if deep then 1.5 else 1)),
		nodeBudget = if deep then 650000 else 260000,
		estimateSea = settings.seaGuess, mixedGlobal = settings.mixedGlobal, prior = prior}
	local result = Solver.solve(input)
	if not result.ok and forced and next(forced) then
		input.forced = nil
		local retry = Solver.solve(input)
		if retry.ok then
			retry.flagsBad = true
			result = retry
		end
	end
	cachedKey, cachedResult, cachedClueTiles, cachedClueCount = key, result, clueTiles, #clues
	-- analytics
	local a = state.analytics
	a.solves += 1
	a.solveMsSum += result.stats.ms or 0
	a.solveMsMax = math.max(a.solveMsMax, result.stats.ms or 0)
	a.compCacheHits += result.stats.compCacheHits or 0
	return result, clueTiles, #clues, false
end
local function getAudit(board, detected, mainResult)
	if not settings.trustFlags then return mainResult end
	if not (settings.wrongflag or settings.autoUnflag) then return mainResult end
	local hasFlag = false
	for _, tile in ipairs(board.tiles) do
		if tile.flagged then hasFlag = true; break end
	end
	if not hasFlag then return mainResult end
	local totalMines = detected or (if settings.mines > 0 then settings.mines else nil)
	local key = board.layoutRev .. ":" .. board.revision .. "|" .. solveEpoch .. "|" .. (totalMines or 0) .. "|audit"
	if auditKey == key then return auditResult end
	if os.clock() - lastAuditAt < 0.4 and auditResult then return auditResult end
	lastAuditAt = os.clock()
	local clues = board:clues()
	local res = Solver.solve({clues = clues, allIds = board:hiddenIds(), totalMines = totalMines,
		timeMs = settings.solveMs, maxComponent = settings.maxComp, estimateSea = false,
		mixedGlobal = settings.mixedGlobal})
	auditKey, auditResult = key, res
	return res
end

----------------------------------------------------------------------
-- 6. Flag remote
----------------------------------------------------------------------
local events = ReplicatedStorage:FindFirstChild("Events")
local flagEvents = events and events:FindFirstChild("FlagEvents")
local placeFlag = flagEvents and flagEvents:FindFirstChild("PlaceFlag")
local flagless = info and info:FindFirstChild("Flagless")
local requestArgument
local nextLookup = 0
local function getFlagArgument()
	if requestArgument then return requestArgument end
	if os.clock() < nextLookup then return nil end
	nextLookup = os.clock() + 5
	local found = false
	pcall(function()
		local closures = filtergc("function", {Constants = {"PlaceFlag"}, IgnoreExecutor = true}, false)
		for _, closure in ipairs(closures) do
			if not string.find(debug.info(closure, "s"), "ReplicatedFirst.MouseControl", 1, true) then continue end
			for _, value in pairs(debug.getupvalues(closure)) do
				if type(value) == "string" and value:match("^%d+$") then
					requestArgument = value
					found = true
					return
				end
			end
		end
	end)
	if found then return requestArgument end
	return nil
end
-- best-effort new-game remote
local newGameRemote, nextNewGameLookup = nil, 0
local function findNewGameRemote()
	if newGameRemote then return newGameRemote end
	if os.clock() < nextNewGameLookup then return nil end
	nextNewGameLookup = os.clock() + 10
	if not events then return nil end
	for _, name in ipairs({"Play", "Start", "StartGame", "NewGame", "Join", "Ready", "PlayAgain"}) do
		local r = events:FindFirstChild(name, true)
		if r and r:IsA("RemoteEvent") then newGameRemote = r; return r end
	end
	return nil
end

----------------------------------------------------------------------
-- 7. Visuals (pooled / budgeted / tint modes)
----------------------------------------------------------------------
local markers, labels, pairBeams = {}, {}, {}
local adornPool, labelPool = {}, {}
local pulseList = {}
local tinted = {}
local route = Instance.new("BillboardGui")
route.Name = "NextTile"
route.Size = UDim2.fromOffset(140, 28)
route.StudsOffsetWorldSpace = Vector3.new(0, 3.6, 0)
route.AlwaysOnTop = true
route.Enabled = false
route.Parent = overlay
local routeLabel = Instance.new("TextLabel")
routeLabel.Size = UDim2.fromScale(1, 1)
routeLabel.BackgroundColor3 = Color3.fromRGB(16, 24, 29)
routeLabel.BackgroundTransparency = 0.15
routeLabel.Font = Enum.Font.GothamBold
routeLabel.TextSize = 13
routeLabel.Parent = route

local function makeBeam(color, width, transparency)
	local pa = Instance.new("Part")
	pa.Anchored = true; pa.CanCollide = false; pa.Transparency = 1
	pa.Size = Vector3.new(0.1, 0.1, 0.1); pa.Parent = overlay
	local pb = pa:Clone(); pb.Parent = overlay
	local aa = Instance.new("Attachment"); aa.Parent = pa
	local ab = Instance.new("Attachment"); ab.Parent = pb
	local beam = Instance.new("Beam")
	beam.Attachment0 = aa; beam.Attachment1 = ab
	beam.Color = ColorSequence.new(color)
	beam.Width0 = width; beam.Width1 = width
	beam.Transparency = NumberSequence.new(transparency)
	beam.FaceCamera = true
	beam.Parent = overlay
	return {pa = pa, pb = pb, beam = beam}
end
local routeBeam = makeBeam(colors.suggest, 0.16, 0.35)
routeBeam.beam.Enabled = false

local function acquireAdorn()
	local a = table.remove(adornPool)
	if not a then
		a = Instance.new("BoxHandleAdornment")
		a.ZIndex = 3
		a.AlwaysOnTop = true
		a.Parent = overlay
	end
	return a
end
local function releaseAdorn(a)
	a.Adornee = nil
	if #adornPool < 800 then table.insert(adornPool, a) else a:Destroy() end
end
local function showMarker(tile, color, transparency, active, pulse)
	local part = tile.part
	local entry = markers[part]
	if not entry then
		entry = {adorn = acquireAdorn(), base = transparency, pulse = false}
		markers[part] = entry
	end
	local a = entry.adorn
	a.Adornee = part
	a.Size = Vector3.new(part.Size.X * 0.92, 0.08, part.Size.Z * 0.92)
	a.CFrame = CFrame.new(0, part.Size.Y / 2 + 0.08, 0)
	a.Color3 = color
	entry.base = transparency
	entry.pulse = pulse or false
	if not pulse then a.Transparency = transparency end
	active[part] = true
	if entry.pulse then table.insert(pulseList, entry) end
end
local function acquireLabel()
	local e = table.remove(labelPool)
	if not e then
		local gui = Instance.new("BillboardGui")
		gui.Size = UDim2.fromOffset(56, 20)
		gui.StudsOffsetWorldSpace = Vector3.new(0, 2.2, 0)
		gui.AlwaysOnTop = true
		gui.Parent = overlay
		local label = Instance.new("TextLabel")
		label.Size = UDim2.fromScale(1, 1)
		label.BackgroundTransparency = 1
		label.Font = Enum.Font.GothamBold
		label.TextSize = 14
		label.TextStrokeTransparency = 0.4
		label.Parent = gui
		e = {gui = gui, label = label}
	end
	return e
end
local function showLabel(tile, text, color, active)
	local part = tile.part
	local entry = labels[part]
	if not entry then
		entry = acquireLabel()
		labels[part] = entry
	end
	entry.gui.Adornee = part
	entry.gui.Enabled = true
	entry.label.Text = text
	entry.label.TextColor3 = color
	active[part] = true
end
state.restoreTints = function()
	for part, original in pairs(tinted) do
		pcall(function() part.Color = original end)
	end
	table.clear(tinted)
end
local function showTint(tile, color, active)
	local part = tile.part
	if not tinted[part] then tinted[part] = part.Color end
	part.Color = color
	active[part] = true
end

-- Minimap
local numberColors = {
	Color3.fromRGB(90, 160, 255), Color3.fromRGB(90, 220, 120), Color3.fromRGB(255, 100, 100),
	Color3.fromRGB(150, 120, 255), Color3.fromRGB(255, 140, 60), Color3.fromRGB(80, 220, 220),
	Color3.fromRGB(230, 230, 230), Color3.fromRGB(170, 170, 170),
}
local function mmEnsure()
	if not drawingLib or not drawingLib.new then return nil end
	if state.mm then return state.mm end
	local okc, mm = pcall(function()
		return {objects = {}, player = drawingLib.new("Circle"), target = drawingLib.new("Square"),
			legend = drawingLib.new("Text"), key = nil}
	end)
	if not okc then return nil end
	mm.player.Filled = true
	mm.player.Color = Color3.fromRGB(255, 255, 255)
	mm.player.Transparency = 0.9
	mm.target.Filled = false
	mm.target.Thickness = 2
	mm.target.Color = colors.suggest
	mm.target.Visible = false
	mm.legend.Size = 13
	mm.legend.Color = Color3.fromRGB(200, 200, 200)
	mm.legend.Outline = true
	mm.legend.Visible = false
	state.mm = mm
	return mm
end
local function mmBuild(board, probs, estimated)
	local mm = mmEnsure()
	local bounds = board.grid
	if not mm or not bounds or not bounds.minX then return end
	if #board.tiles > 1600 then return end
	local scale = settings.minimapScale
	local key = board.layoutRev .. "|" .. scale
	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
	local width = (bounds.maxX - bounds.minX + 1) * scale
	local x0 = math.max(10, vp.X - width - 20)
	local y0 = 90
	if mm.key ~= key then
		for _, o in pairs(mm.objects) do
			pcall(function() o.sq:Remove() end)
			if o.txt then pcall(function() o.txt:Remove() end) end
		end
		table.clear(mm.objects)
		mm.key = key
		mm.x0, mm.y0, mm.scale = x0, y0, scale
		mm.minX, mm.minZ = bounds.minX, bounds.minZ
		for _, tile in ipairs(board.tiles) do
			local okc, obj = pcall(function()
				local sq = drawingLib.new("Square")
				sq.Filled = true
				sq.Thickness = 1
				sq.Size = Vector2.new(scale - 1, scale - 1)
				sq.Position = Vector2.new(x0 + (tile.x - bounds.minX) * scale, y0 + (tile.z - bounds.minZ) * scale)
				local txt
				if tile.number ~= nil and tile.number > 0 then
					txt = drawingLib.new("Text")
					txt.Text = tostring(tile.number)
					txt.Size = math.max(8, scale)
					txt.Center = true
					txt.Position = sq.Position + Vector2.new((scale - 1) / 2, (scale - 1) / 2)
					txt.Color = numberColors[tile.number] or Color3.new(1, 1, 1)
					txt.Outline = true
				end
				return {sq = sq, txt = txt}
			end)
			if okc then mm.objects[tile.id] = obj end
		end
		mm.legend.Position = Vector2.new(x0, y0 + (bounds.maxZ - bounds.minZ + 1) * scale + 4)
		mm.legend.Visible = true
	end
	for _, tile in ipairs(board.tiles) do
		local obj = mm.objects[tile.id]
		if obj then
			local c
			if tile.number ~= nil then
				c = Color3.fromRGB(38, 42, 50)
				if obj.txt then
					obj.txt.Text = tostring(tile.number)
					obj.txt.Visible = tile.number > 0
				end
			elseif tile.mine then
				c = colors.bomb
			elseif tile.flagged then
				c = Color3.fromRGB(210, 210, 220)
			else
				local p = probs[tile.id]
				c = if p ~= nil then riskColor(p) else Color3.fromRGB(70, 74, 82)
			end
			obj.sq.Color = c
		end
	end
	mm.legend.Text = ("board %dx%d"):format(bounds.maxX - bounds.minX + 1, bounds.maxZ - bounds.minZ + 1)
end

----------------------------------------------------------------------
-- 8. Automation helpers
----------------------------------------------------------------------
local cooldowns = setmetatable({}, {__mode = "k"})
local pendingFlag, pendingOpen, pendingUnflag, pendingGuess
local lastFlagAt, lastOpenAt, lastGuessAt, lastUnflagAt = -math.huge, -math.huge, -math.huge, -math.huge
local lastMoveTarget, lastMoveAt
local lastCleared = false
local function getHumanoid()
	local character = player.Character
	return character and character:FindFirstChildOfClass("Humanoid")
end
local function moveTo(part)
	local humanoid = getHumanoid()
	if not humanoid then return end
	local now = os.clock()
	if lastMoveTarget == part and now - lastMoveAt < 1 then return end
	lastMoveTarget, lastMoveAt = part, now
	humanoid:MoveTo(part.Position)
end
local function teleportTo(part, root)
	pcall(function()
		root.CFrame = part.CFrame * CFrame.new(0, 3, 0)
		root.AssemblyLinearVelocity = Vector3.new(0, -60, 0)
	end)
end
local function walkPath(tiles, startTile, target)
	if not startTile or startTile.number == nil then return nil end
	local goal = {}
	for _, d in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
		local gx, gz = target.x + d[1], target.z + d[2]
		for _, nb in ipairs(target.neighbors) do
			if nb.x == gx and nb.z == gz then goal[nb] = true end
		end
	end
	if goal[startTile] then return {} end
	local prev, queue, head = {[startTile] = false}, {startTile}, 1
	local found
	while head <= #queue do
		local cur = queue[head]; head += 1
		for _, d in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
			local gx, gz = cur.x + d[1], cur.z + d[2]
			for _, nb in ipairs(cur.neighbors) do
				if nb.x == gx and nb.z == gz and prev[nb] == nil and nb.number ~= nil then
					prev[nb] = cur
					if goal[nb] then found = nb; break end
					table.insert(queue, nb)
				end
			end
			if found then break end
		end
		if found then break end
	end
	if not found then return nil end
	local path, cur = {}, found
	while cur do
		table.insert(path, 1, cur.part)
		cur = prev[cur]
	end
	table.remove(path, 1)
	return path
end
-- BFS distances over revealed tiles from a start tile
local function revealedDistances(startTile)
	local dist = {}
	if not startTile or startTile.number == nil then return dist end
	dist[startTile] = 0
	local queue, head = {startTile}, 1
	while head <= #queue do
		local cur = queue[head]; head += 1
		local d = dist[cur]
		for _, nb in ipairs(cur.neighbors) do
			if nb.number ~= nil and dist[nb] == nil then
				dist[nb] = d + 1
				table.insert(queue, nb)
			end
		end
	end
	return dist
end
-- route planner: order safe targets by walk distance then greedy nearest-neighbor
local function planRoute(board, startTile, safeTiles)
	local dist = revealedDistances(startTile)
	local entries = {}
	for _, t in ipairs(safeTiles) do
		local best
		for _, nb in ipairs(t.neighbors) do
			local d = dist[nb]
			if d ~= nil and (not best or d < best) then best = d end
		end
		table.insert(entries, {tile = t, d = best or math.huge})
	end
	table.sort(entries, function(a, b) return a.d < b.d end)
	local route, remaining = {}, {}
	for i = 1, math.min(#entries, 150) do table.insert(remaining, entries[i]) end
	local cur = startTile
	while #remaining > 0 do
		local bestI, bestScore
		for i, e in ipairs(remaining) do
			local score
			if cur then
				score = math.abs(e.tile.x - cur.x) + math.abs(e.tile.z - cur.z) + e.d * 0.15
			else
				score = e.d
			end
			if not bestScore or score < bestScore then bestI, bestScore = i, score end
		end
		local e = table.remove(remaining, bestI)
		table.insert(route, e.tile)
		cur = e.tile
	end
	return route
end

----------------------------------------------------------------------
-- 9. Camera / inspector / keybinds
----------------------------------------------------------------------
state.setTopDown = function(enabled)
	local cam = workspace.CurrentCamera
	if not cam then return end
	if enabled then
		if not state.camSaved then
			state.camSaved = {type = cam.CameraType, subject = cam.CameraSubject, cframe = cam.CFrame}
		end
		cam.CameraType = Enum.CameraType.Scriptable
	else
		if state.camSaved then
			cam.CameraType = state.camSaved.type
			cam.CameraSubject = state.camSaved.subject
			cam.CFrame = state.camSaved.cframe
			state.camSaved = nil
		end
	end
end
state.restoreCamera = function()
	if state.camSaved then state.setTopDown(false) end
end
local function updateTopDown(board)
	if not settings.topDown then return end
	local cam = workspace.CurrentCamera
	local grid = board and board.grid
	if not cam or not grid or not grid.minX then return end
	local cx = grid.rawMinX + (grid.minX + grid.maxX) * 0.5 * grid.cellX
	local cz = grid.rawMinZ + (grid.minZ + grid.maxZ) * 0.5 * grid.cellZ
	local h = settings.topDownHeight
	cam.CFrame = CFrame.new(cx, h, cz + h * 0.15) * CFrame.Angles(-math.rad(80), 0, 0)
end
local function mouseTile(board)
	local cam = workspace.CurrentCamera
	if not cam or not board then return nil end
	local loc = UserInputService:GetMouseLocation()
	local ray = cam:ScreenPointToRay(loc.X, loc.Y)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = {overlay, player.Character}
	local hit = workspace:Raycast(ray.Origin, ray.Direction * 600, params)
	if hit then return board.byPart[hit.Instance] end
	return nil
end
local function updateInspector(board, result)
	if not settings.inspector or not drawingLib then return end
	if not state.inspectorText then
		local okt, t = pcall(function() return drawingLib.new("Text") end)
		if not okt then return end
		t.Size = 14; t.Outline = true; t.Color = Color3.fromRGB(230, 230, 230); t.Visible = false
		state.inspectorText = t
	end
	local t = state.inspectorText
	local tile = mouseTile(board)
	if tile then
		local loc = UserInputService:GetMouseLocation()
		t.Position = Vector2.new(loc.X + 14, loc.Y + 10)
		local p = result and result.probs[tile.id]
		local est = result and result.estimated[tile.id]
		local line
		if tile.number ~= nil then
			line = ("clue %d | flags %d | hidden %d"):format(tile.number, tile.flaggedNeighbors, tile.hiddenNeighbors)
		elseif tile.mine then
			line = "mine (revealed)"
		elseif p ~= nil then
			line = ("risk %s%.1f%% | clues %d | hidden nb %d"):format(
				if est then "~" else "", p * 100, tile.revealedNeighbors, tile.hiddenNeighbors)
		else
			line = ("hidden | flags %d"):format(tile.flaggedNeighbors)
		end
		t.Text = line
		t.Visible = true
	else
		t.Visible = false
	end
end
state.panic = function()
	settings.auto = false
	settings.autoOpen = false
	settings.autoGuess = false
	settings.autoUnflag = false
	settings.autoNewGame = false
	state.walk = nil
	state.route = nil
	pendingFlag, pendingOpen, pendingUnflag, pendingGuess = nil, nil, nil, nil
	if state.frozenRoot then
		pcall(function() state.frozenRoot.Anchored = false end)
		state.frozenRoot = nil
	end
	notify("PANIC: automation stopped.")
end
keyConn = UserInputService.InputBegan:Connect(function(input, gpe)
	if gpe or not settings.keybinds or not state.alive then return end
	local k = input.KeyCode
	if k == Enum.KeyCode.F then
		bump(); notify("Re-solving.")
	elseif k == Enum.KeyCode.G then
		settings.autoOpen = not settings.autoOpen
		state.walk, state.route = nil, nil
		notify("Auto-open: " .. tostring(settings.autoOpen))
	elseif k == Enum.KeyCode.H then
		settings.espMaster = not settings.espMaster
		bump(); notify("ESP: " .. tostring(settings.espMaster))
	elseif k == Enum.KeyCode.P then
		state.panic()
	elseif k == Enum.KeyCode.M then
		settings.minimap = not settings.minimap
		notify("Minimap: " .. tostring(settings.minimap))
	elseif k == Enum.KeyCode.T then
		settings.topDown = not settings.topDown
		state.setTopDown(settings.topDown)
		notify("Top-down: " .. tostring(settings.topDown))
	elseif k == Enum.KeyCode.R then
		local board = state.board
		if board and placeFlag and placeFlag:IsA("RemoteEvent") and getFlagArgument() then
			local tile = mouseTile(board)
			if tile and tile.number == nil and not tile.mine then
				pcall(function() placeFlag:FireServer(tile.part, requestArgument, not tile.flagged) end)
			end
		end
	end
end)

----------------------------------------------------------------------
-- 10. Main step (split: board refresh vs automation tick)
----------------------------------------------------------------------
local lastSolvedRev, lastVisualRev, lastFadeAt, lastAnalyticsAt = -1, -1, 0, 0
local lastFadePos, lastInspectorAt, lastNewGameAt = nil, 0, 0
local lastResult, lastClueTiles, lastClueCount, lastCacheHit
local perfEMA, perfLowSince, perfReduced = 1 / 60, nil, false

local function clearWorldVisuals()
	for part, entry in pairs(markers) do
		releaseAdorn(entry.adorn)
		markers[part] = nil
	end
	for part, entry in pairs(labels) do
		entry.gui.Enabled = false
		entry.gui.Adornee = nil
		if #labelPool < 400 then table.insert(labelPool, entry) else entry.gui:Destroy() end
		labels[part] = nil
	end
	for _, b in pairs(pairBeams) do b.pa:Destroy(); b.pb:Destroy() end
	table.clear(pairBeams)
	if state.restoreTints then state.restoreTints() end
	route.Enabled = false
	routeBeam.beam.Enabled = false
end

local function refreshVisuals(board, result, clueTiles, clueCount, audit, position)
	local probs, estimated = result.probs, result.estimated
	local valid = result.ok
	local tiles = board.tiles
	local counts = {safe = 0, bomb = 0, half = 0}
	local active, labelActive = {}, {}
	table.clear(pulseList)
	local pairSet = {}
	if result.pairs then
		for _, pr in ipairs(result.pairs) do pairSet[pr[1]] = true; pairSet[pr[2]] = true end
	end
	local mode = settings.espMode
	local budget = settings.markerBudget
	local labelBudget = settings.labelBudget
	if perfReduced then
		budget = math.floor(budget * 0.5)
		labelBudget = math.floor(labelBudget * 0.5)
	end
	local function fade(base, distance)
		if settings.espFade and distance and settings.fadeRange > 0 then
			return base + math.clamp((distance - settings.fadeRange) / settings.fadeRange, 0, 0.55)
		end
		return base
	end
	-- gather candidates with priority
	local candidates, labelCandidates = {}, {}
	local wrongFlags, flaggedCount, hiddenCount = 0, 0, 0
	local allHiddenMines = board.revision > 0
	local safeTiles = {}
	local nearestSafe, safeDistance, nearestFlaggedSafe, flaggedSafeDistance
	local nearestWrong, wrongDistance
	local flaggedSafe = 0
	local guess, guessRisk, guessDistance, guessEstimated, guessInfo, guessPair, guessScore
	local revealed = 0
	for _, tile in ipairs(tiles) do
		if tile.number ~= nil then
			revealed += 1
			if settings.clueAudit and tile.number > 0 then
				local fc = tile.flaggedNeighbors
				if fc == tile.number then
					table.insert(candidates, {tile = tile, color = colors.ok, trans = 0.62, pri = 1, pulse = false})
				elseif fc > tile.number then
					table.insert(candidates, {tile = tile, color = colors.over, trans = 0.4, pri = 2, pulse = false})
				end
			end
			if settings.clueRemain and tile.number > 0 and tile.hiddenNeighbors > 0 then
				local remain = tile.number - tile.flaggedNeighbors
				local distance = position and (position - tile.part.Position).Magnitude
				if distance and distance <= settings.labelRange then
					table.insert(labelCandidates, {tile = tile, text = tostring(remain),
						color = if remain == 0 then colors.ok else colors.suggest,
						dist = distance, pri = 0})
				end
			end
			continue
		end
		if tile.mine then continue end
		hiddenCount += 1
		if tile.flagged then flaggedCount += 1 end
		local risk = probs[tile.id]
		local isEstimate = estimated[tile.id] == true
		local exact = risk ~= nil and not isEstimate
		local key
		if exact then
			if risk == 0 then key = "safe"
			elseif risk == 1 then key = "bomb"
			elseif math.abs(risk - 0.5) < 1e-9 then key = "half" end
		end
		if key then counts[key] += 1 end
		if risk ~= 1 then allHiddenMines = false end
		local distance = position and (position - tile.part.Position).Magnitude
		local wrong = tile.flagged and audit.ok and audit.probs[tile.id] == 0 and not audit.estimated[tile.id]
		if wrong then
			wrongFlags += 1
			if settings.wrongflag then
				table.insert(candidates, {tile = tile, color = colors.wrong, trans = fade(0.25, distance), pri = 9, pulse = false})
			end
			if distance and (not wrongDistance or distance < wrongDistance) then
				nearestWrong, wrongDistance = tile, distance
			end
		end
		if key == "safe" and not tile.flagged then
			table.insert(safeTiles, {tile = tile, dist = distance or math.huge})
			if distance and (not safeDistance or distance < safeDistance) then
				nearestSafe, safeDistance = tile, distance
			end
		elseif key == "safe" and tile.flagged then
			flaggedSafe += 1
			if distance and (not flaggedSafeDistance or distance < flaggedSafeDistance) then
				nearestFlaggedSafe, flaggedSafeDistance = tile, distance
			end
		end
		if not wrong and settings.espMaster and mode ~= 3 then
			if settings.heatmap and risk ~= nil then
				table.insert(candidates, {tile = tile, color = riskColor(risk),
					trans = fade(if exact and (risk == 0 or risk == 1) then 0.3 else 0.5, distance),
					pri = if exact and (risk == 0 or risk == 1) then 6 else 3, pulse = false, dist = distance})
			elseif key and settings[key] and (not tile.flagged or key == "safe") then
				table.insert(candidates, {tile = tile, color = colors[key],
					trans = fade(if key == "safe" and tile.flagged then 0.18 else 0.38, distance),
					pri = 7, pulse = false, dist = distance})
			end
		end
		if settings.labels and risk ~= nil and distance and distance <= settings.labelRange then
			if (risk > 0 and risk < 1) or settings.labelAll then
				local text = (if isEstimate then "~" else "") .. string.format("%.0f%%", risk * 100)
				if pairSet[tile.id] and math.abs(risk - 0.5) < 1e-9 then text ..= " ½" end
				table.insert(labelCandidates, {tile = tile, text = text, color = riskColor(risk),
					dist = distance, pri = if exact then 2 else 1})
			end
		end
		-- guess ranking
		if not tile.flagged and risk ~= nil and risk > 0 and risk < 1 and settings.suggest and valid and position then
			local info = tile.revealedNeighbors
			local isPair = pairSet[tile.id] == true
			local hiddenNb = tile.hiddenNeighbors
			local seaAdj = hiddenNb >= 6
			local score = info * 2 + hiddenNb + (if seaAdj then 3 else 0)
			local better
			if not guess then
				better = true
			elseif settings.guessStrategy == 2 then -- most info
				if math.abs(risk - guessRisk) < 0.02 then
					better = score > guessScore
				else
					better = risk < guessRisk - 1e-9
				end
			elseif settings.guessStrategy == 3 then -- corner-first
				local grid = board.grid
				local cx = math.min(math.abs(tile.x - grid.minX), math.abs(tile.x - grid.maxX))
				local cz = math.min(math.abs(tile.z - grid.minZ), math.abs(tile.z - grid.maxZ))
				local gscore = cx + cz
				if math.abs(risk - guessRisk) < 1e-9 then
					better = gscore < (guessScore or math.huge)
				else
					better = risk < guessRisk - 1e-9
				end
				score = gscore
			elseif settings.guessStrategy == 4 then -- sea-first
				if math.abs(risk - guessRisk) < 1e-9 then
					better = hiddenNb > guessInfo
				else
					better = risk < guessRisk - 1e-9
				end
				score = hiddenNb
			else -- safest + smart tie-break
				if risk < guessRisk - 1e-9 then
					better = true
				elseif math.abs(risk - guessRisk) < 1e-9 then
					if settings.smartGuess then
						if (not isEstimate) ~= (not guessEstimated) then
							better = not isEstimate
						elseif isPair ~= guessPair then
							better = not isPair
						elseif score ~= guessScore then
							better = score > guessScore
						else
							better = distance < (guessDistance or math.huge)
						end
					else
						better = distance < (guessDistance or math.huge)
					end
				end
			end
			if better then
				guess, guessRisk, guessDistance, guessEstimated, guessInfo, guessPair, guessScore =
					tile, risk, distance, isEstimate, info, isPair, score
			end
		end
	end
	-- apply marker budget (priority desc, distance asc)
	table.sort(candidates, function(a, b)
		if a.pri ~= b.pri then return a.pri > b.pri end
		return (a.dist or math.huge) < (b.dist or math.huge)
	end)
	local used = 0
	for _, c in ipairs(candidates) do
		if used >= budget then break end
		if mode == 2 then
			showTint(c.tile, c.color, active)
		else
			showMarker(c.tile, c.color, c.trans, active, c.pulse and settings.pulse and not perfReduced)
		end
		used += 1
	end
	-- labels
	table.sort(labelCandidates, function(a, b)
		if a.pri ~= b.pri then return a.pri > b.pri end
		return a.dist < b.dist
	end)
	for i = 1, math.min(#labelCandidates, labelBudget) do
		local c = labelCandidates[i]
		showLabel(c.tile, c.text, c.color, labelActive)
	end
	-- pair beams
	local pairActive = {}
	if settings.pairEsp and result.pairs and mode ~= 3 then
		local shown = 0
		for _, pr in ipairs(result.pairs) do
			if shown >= 12 then break end
			local ta, tb = board.tiles[pr[1]], board.tiles[pr[2]]
			if ta and tb and position then
				local d = (position - ta.part.Position).Magnitude
				if d <= 120 then
					local key = pr[1] .. "|" .. pr[2]
					local b = pairBeams[key]
					if not b then
						b = makeBeam(colors.half, 0.1, 0.4)
						pairBeams[key] = b
					end
					b.pa.Position = ta.part.Position + Vector3.new(0, 1.2, 0)
					b.pb.Position = tb.part.Position + Vector3.new(0, 1.2, 0)
					b.beam.Enabled = true
					pairActive[key] = true
					shown += 1
				end
			end
		end
	end
	for key, b in pairs(pairBeams) do
		if not pairActive[key] then b.pa:Destroy(); b.pb:Destroy(); pairBeams[key] = nil end
	end
	-- conflicts
	if not valid and settings.conflict then
		for index in pairs(result.conflicts) do
			local tile = clueTiles[index]
			if tile then
				if mode == 2 then showTint(tile, colors.conflict, active)
				else showMarker(tile, colors.conflict, 0.25, active, false) end
			end
		end
	end
	-- first click hint
	local firstClick
	local count = #tiles
	if valid and clueCount == 0 and count > 0 and settings.suggest and board.grid and board.grid.minX then
		local grid = board.grid
		local bestScore
		for _, tile in ipairs(tiles) do
			if tile.number ~= nil or tile.flagged or tile.mine then continue end
			local cx = math.min(math.abs(tile.x - grid.minX), math.abs(tile.x - grid.maxX))
			local cz = math.min(math.abs(tile.z - grid.minZ), math.abs(tile.z - grid.maxZ))
			local score = cx + cz
			if not bestScore or score < bestScore then
				firstClick, bestScore = tile, score
			end
		end
	end
	local cleared = valid and revealed > 0 and hiddenCount > 0 and allHiddenMines
	if cleared and not lastCleared then state.boardsSolved += 1 end
	lastCleared = cleared
	-- route marker
	local nextMove, routeTile, routeText, routeColor = "", nil, nil, nil
	local autoTarget, autoIsGuess
	if not valid then
		nextMove = if result.flagsBad == nil and next(result.conflicts) then
			"\nClues contradict near orange tiles — check flags."
		else "\nWaiting for consistent clues."
	elseif count == 0 then
		nextMove = "\nWaiting for tiles."
	elseif cleared then
		nextMove = "\nBoard cleared. Nice."
	elseif clueCount == 0 then
		if firstClick then
			if mode == 2 then showTint(firstClick, colors.suggest, active)
			else showMarker(firstClick, colors.suggest, 0.35, active, settings.pulse) end
			routeTile, routeText, routeColor = firstClick, "FIRST CLICK", colors.suggest
			autoTarget = firstClick
		end
		nextMove = "\nOpen a corner tile to start solving."
	elseif nearestSafe then
		routeTile, routeText, routeColor = nearestSafe, "SAFE", colors.safe
		nextMove = ("\nNearest safe tile: %.0f studs."):format(safeDistance)
		autoTarget = nearestSafe
	elseif flaggedSafe > 0 then
		if nearestFlaggedSafe then
			routeTile, routeText, routeColor = nearestFlaggedSafe, "UNFLAG", colors.safe
		end
		nextMove = ("\nUnflag a green tile (%d flagged)."):format(flaggedSafe)
	elseif wrongFlags > 0 then
		if nearestWrong then
			routeTile, routeText, routeColor = nearestWrong, "WRONG FLAG", colors.wrong
		end
		nextMove = ("\n%d wrong flag(s) — remove magenta."):format(wrongFlags)
	elseif guess and not settings.noGuess then
		if mode == 2 then showTint(guess, colors.suggest, active)
		else showMarker(guess, colors.suggest, 0.35, active, settings.pulse) end
		routeTile = guess
		routeText = "GUESS " .. (if guessEstimated then "~" else "") .. string.format("%.0f%%", guessRisk * 100)
		routeColor = colors.suggest
		nextMove = ("\nBlue guess: %s%.0f%% mine risk%s."):format(
			if guessEstimated then "~" else "", guessRisk * 100,
			if guessEstimated then " (estimated)" else " (exact)")
		autoTarget, autoIsGuess = guess, true
	else
		nextMove = "\nNo proven safe move."
	end
	if result.flagsBad then nextMove ..= "\nA flag contradicted the clues (ignored)." end
	if result.stats.mineMismatch then nextMove ..= "\nMine count setting does not fit the board." end
	route.Enabled = routeTile ~= nil and mode ~= 3
	route.Adornee = routeTile and routeTile.part or nil
	if routeTile then
		routeLabel.Text = routeText
		routeLabel.TextColor3 = routeColor
	end
	-- release inactive
	for part, entry in pairs(markers) do
		if not active[part] then
			releaseAdorn(entry.adorn)
			markers[part] = nil
		end
	end
	for part, entry in pairs(labels) do
		if not labelActive[part] then
			entry.gui.Enabled = false
			entry.gui.Adornee = nil
			if #labelPool < 400 then table.insert(labelPool, entry) else entry.gui:Destroy() end
			labels[part] = nil
		end
	end
	for part in pairs(tinted) do
		if not active[part] then
			pcall(function() part.Color = tinted[part] end)
			tinted[part] = nil
		end
	end
	-- route beam
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	if settings.beam and routeTile and root and mode ~= 3 then
		routeBeam.pa.Position = root.Position
		routeBeam.pb.Position = routeTile.part.Position + Vector3.new(0, 1, 0)
		routeBeam.beam.Color = ColorSequence.new(routeColor or colors.suggest)
		routeBeam.beam.Enabled = true
	else
		routeBeam.beam.Enabled = false
	end
	-- histogram + export
	local buckets = {0, 0, 0, 0, 0}
	for _, tile in ipairs(tiles) do
		local p = probs[tile.id]
		if p ~= nil and tile.number == nil and not tile.mine then
			local b = math.clamp(math.floor(p * 5) + 1, 1, 5)
			buckets[b] += 1
		end
	end
	setTextSafe(histText, ("0-20%%: %d | 20-40%%: %d | 40-60%%: %d | 60-80%%: %d | 80-100%%: %d"):format(
		buckets[1], buckets[2], buckets[3], buckets[4], buckets[5]))
	state.lastExport = nil
	pcall(function()
		local export = {stats = result.stats, pairs = result.pairs, probs = {}}
		for _, tile in ipairs(tiles) do
			local p = probs[tile.id]
			if p ~= nil then
				export.probs[tile.x .. "," .. tile.z] = {p = p, est = estimated[tile.id] == true}
			end
		end
		state.lastExport = HttpService:JSONEncode(export)
	end)
	return {
		counts = counts, wrongFlags = wrongFlags, flaggedCount = flaggedCount, hiddenCount = hiddenCount,
		revealed = revealed, cleared = cleared, safeTiles = safeTiles, nearestSafe = nearestSafe,
		safeDistance = safeDistance, nearestWrong = nearestWrong, guess = guess, guessRisk = guessRisk,
		guessEstimated = guessEstimated, autoTarget = autoTarget, autoIsGuess = autoIsGuess,
		nextMove = nextMove, routeTile = routeTile, firstClick = firstClick,
	}
end

-- lazy board dump
state.buildDump = function()
	local board = state.board
	local result = lastResult
	if not board or not board.grid or not board.grid.minX then return "" end
	local grid = board.grid
	local lookup = {}
	for _, tile in ipairs(board.tiles) do lookup[tile.x .. "," .. tile.z] = tile end
	local lines = {}
	for z = grid.minZ, grid.maxZ do
		local row = {}
		for x = grid.minX, grid.maxX do
			local t = lookup[x .. "," .. z]
			if not t then table.insert(row, " ")
			elseif t.number ~= nil then table.insert(row, tostring(t.number))
			elseif t.mine then table.insert(row, "X")
			elseif t.flagged then table.insert(row, "F")
			else
				local p = result and result.probs[t.id]
				table.insert(row, if p == nil then "?" elseif p == 0 then "." elseif p == 1 then "*" else tostring(math.floor(p * 9 + 0.5)))
			end
		end
		table.insert(lines, table.concat(row))
	end
	return table.concat(lines, "\n")
end

local function automationTick(board, ctx, detected)
	local now = os.clock()
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local humanoid = getHumanoid()
	local playing = player.Team ~= nil and player.Team == Teams:FindFirstChild("Playing")
	local alive = humanoid and humanoid.Health > 0
	local eligible = playing and root and alive
	local flagEligible = eligible and not (flagless and flagless:IsA("BoolValue") and flagless.Value)
	local parts = board.parts
	local result = lastResult
	local probs = result.probs
	local position = root and root.Position
	-- death cleanup
	if not alive then
		if state.frozenRoot then
			pcall(function() state.frozenRoot.Anchored = false end)
			state.frozenRoot = nil
		end
		state.walk, state.route = nil, nil
		pendingFlag, pendingOpen, pendingUnflag, pendingGuess = nil, nil, nil, nil
	end
	-- resolve pending
	if pendingFlag then
		local _, flagged = readTile(pendingFlag.part)
		if pendingFlag.part.Parent == parts and flagged then
			state.flagsPlaced += 1
			pendingFlag = nil
		elseif pendingFlag.part.Parent ~= parts or now >= pendingFlag.deadline then
			cooldowns[pendingFlag.part] = now + 5
			pendingFlag = nil
		end
	end
	if pendingOpen then
		local number, _, mine = readTile(pendingOpen.part)
		if pendingOpen.part.Parent == parts and (number ~= nil or mine) then
			if pendingOpen.guess then
				state.guesses += 1
				state.analytics.expectedDeaths += pendingOpen.risk or 0
			else
				state.tilesOpened += 1
			end
			pendingOpen = nil
		elseif pendingOpen.part.Parent ~= parts or now >= pendingOpen.deadline then
			cooldowns[pendingOpen.part] = now + 3
			pendingOpen = nil
			state.walk = nil
		end
	end
	if pendingUnflag then
		local _, flagged = readTile(pendingUnflag.part)
		if pendingUnflag.part.Parent == parts and not flagged then
			state.unflagged += 1
			pendingUnflag = nil
		elseif pendingUnflag.part.Parent ~= parts or now >= pendingUnflag.deadline then
			cooldowns[pendingUnflag.part] = now + 8
			pendingUnflag = nil
		end
	end
	-- flag candidates (burst)
	local flagStatus = "Off"
	if settings.auto then
		if not flagEligible then
			flagStatus = "Waiting until you are playing"
		elseif not placeFlag or not placeFlag:IsA("RemoteEvent") or not getFlagArgument() then
			flagStatus = "Flag control unavailable"
		else
			flagStatus = ("%d placed | %d studs | %d ms"):format(state.flagsPlaced, settings.radius, settings.delayMs)
			if not pendingFlag and now - lastFlagAt >= settings.delayMs / 1000 then
				local placed = 0
				local threshold = settings.flagThreshold / 100
				for _, tile in ipairs(board.tiles) do
					if placed >= settings.flagBurst then break end
					if tile.number == nil and not tile.mine and not tile.flagged then
						local p = probs[tile.id]
						if p ~= nil and p >= threshold and (p == 1 or not result.estimated[tile.id]) then
							local d = position and (position - tile.part.Position).Magnitude
							if d and d <= settings.radius and (cooldowns[tile.part] or 0) < now then
								cooldowns[tile.part] = now + 2
								lastFlagAt = now
								pendingFlag = {part = tile.part, deadline = now + 1.5}
								placeFlag:FireServer(tile.part, requestArgument, true)
								placed += 1
								break -- one pending at a time; burst across ticks
							end
						end
					end
				end
			end
		end
	end
	-- auto-unflag
	if settings.autoUnflag and flagEligible and ctx.nearestWrong and placeFlag and placeFlag:IsA("RemoteEvent")
		and getFlagArgument() and not pendingUnflag and now - lastUnflagAt >= 0.4 then
		local part = ctx.nearestWrong.part
		if (cooldowns[part] or 0) < now then
			local _, flagged = readTile(part)
			if flagged and part.Parent == parts then
				cooldowns[part] = now + 3
				lastUnflagAt = now
				pendingUnflag = {part = part, deadline = now + 1.5}
				placeFlag:FireServer(part, requestArgument, false)
			end
		end
	end
	-- auto-open
	local openStatus = "Off"
	if settings.autoOpen then
		if not eligible then
			openStatus = "Waiting until you are playing"
			if state.frozenRoot then
				pcall(function() state.frozenRoot.Anchored = false end)
				state.frozenRoot = nil
			end
		elseif not result.ok then
			openStatus = "Paused: board inconsistent"
		else
			local mode = if settings.teleport then "teleport" else "walk"
			openStatus = ("%s | %d opened | %d guesses"):format(mode, state.tilesOpened, state.guesses)
			-- pick target: route first, then ctx fallback
			local target, autoIsGuess
			if settings.routePlan and state.route then
				while #state.route > 0 do
					local t = state.route[1]
					local p = probs[t.id]
					if t.part.Parent == parts and t.number == nil and not t.mine and not t.flagged
						and p == 0 and not result.estimated[t.id] then
						target = t
						break
					end
					table.remove(state.route, 1)
				end
			end
			if not target then
				target = ctx.autoTarget
				autoIsGuess = ctx.autoIsGuess
			end
			if target and (target.flagged or target.mine) then target = nil end
			if target and autoIsGuess then
				if settings.noGuess or not settings.autoGuess then
					target = nil
				elseif ctx.guessRisk and ctx.guessRisk > settings.maxGuessRisk / 100 then
					openStatus ..= (" | guess too risky (%.0f%% > %d%%)"):format(ctx.guessRisk * 100, settings.maxGuessRisk)
					target = nil
				elseif now - lastGuessAt < settings.guessCooldown then
					target = nil
				elseif settings.guessConfirm then
					if not pendingGuess or pendingGuess.tile ~= target then
						pendingGuess = {tile = target, deadline = now + 1.5, risk = ctx.guessRisk}
					end
					if now < pendingGuess.deadline then
						routeLabel.Text = ("GUESS %.0f%% in %.1fs"):format(ctx.guessRisk * 100, pendingGuess.deadline - now)
						target = nil
					else
						pendingGuess = nil
					end
				end
			else
				pendingGuess = nil
			end
			if target then
				local number, flagged, mine = readTile(target.part)
				if target.part.Parent ~= parts or number ~= nil or flagged or mine then target = nil end
			end
			local walked = false
			if target and not settings.teleport and settings.safeWalk then
				local startTile = board:cellOf(root)
				if not state.walk or state.walk.target ~= target or state.walk.rev ~= board.revision then
					local path = walkPath(board.tiles, startTile, target)
					if not path then
						table.sort(ctx.safeTiles, function(a, b) return a.dist < b.dist end)
						for i = 1, math.min(#ctx.safeTiles, 40) do
							local alt = ctx.safeTiles[i].tile
							if alt ~= target and not alt.flagged then
								local p = walkPath(board.tiles, startTile, alt)
								if p then
									target, autoIsGuess = alt, false
									path = p
									break
								end
							end
						end
					end
					state.walk = {target = target, path = path, idx = 1, rev = board.revision}
				end
				local w = state.walk
				if w and w.path then
					if w.idx <= #w.path then
						moveTo(w.path[w.idx])
						if root and (root.Position - w.path[w.idx].Position).Magnitude < 2.5 then
							w.idx += 1
						end
						walked = true
					else
						moveTo(target.part)
						walked = true
						if not pendingOpen or pendingOpen.part ~= target.part then
							if autoIsGuess then lastGuessAt = now end
							pendingOpen = {part = target.part, deadline = now + 8, guess = autoIsGuess, risk = ctx.guessRisk}
						end
					end
				else
					openStatus ..= " | no safe walk path"
					target = nil
				end
			end
			if target and not walked then
				if settings.teleport then
					if not pendingOpen and now - lastOpenAt >= settings.openDelay / 1000 then
						lastOpenAt = now
						if autoIsGuess then lastGuessAt = now end
						pendingOpen = {part = target.part, deadline = now + 1.5, guess = autoIsGuess, risk = ctx.guessRisk}
						teleportTo(target.part, root)
					end
				else
					moveTo(target.part)
					if not pendingOpen or pendingOpen.part ~= target.part then
						if autoIsGuess then lastGuessAt = now end
						pendingOpen = {part = target.part, deadline = now + 8, guess = autoIsGuess, risk = ctx.guessRisk}
					end
				end
			end
			if settings.freeze and root then
				local shouldFreeze = settings.teleport or not target or (settings.safeWalk and not walked and not settings.teleport)
				if shouldFreeze then
					if not root.Anchored then pcall(function() root.Anchored = true end) end
					state.frozenRoot = root
				elseif root.Anchored then
					pcall(function() root.Anchored = false end)
					state.frozenRoot = nil
				end
			elseif state.frozenRoot then
				pcall(function() state.frozenRoot.Anchored = false end)
				state.frozenRoot = nil
			end
		end
	elseif state.frozenRoot then
		pcall(function() state.frozenRoot.Anchored = false end)
		state.frozenRoot = nil
	end
	-- auto new game (experimental)
	if settings.autoNewGame and (ctx.cleared or (humanoid and humanoid.Health <= 0)) then
		if now - lastNewGameAt > 6 then
			local r = findNewGameRemote()
			if r then
				lastNewGameAt = now
				pcall(function() r:FireServer() end)
			end
		end
	end
	return flagStatus, openStatus
end

local lastCtx
local function step()
	local boardFolder = workspace:FindFirstChild("Flag")
	local parts = boardFolder and boardFolder:FindFirstChild("Parts")
	if not parts then
		if state.board then state.board:destroy(); state.board = nil end
		clearWorldVisuals()
		setTextSafe(status, "Waiting for the board.")
		return
	end
	if not state.board or state.board.parts ~= parts then
		if state.board then state.board:destroy() end
		state.board = Board.new(parts)
		clearWorldVisuals()
		lastSolvedRev, lastVisualRev = -1, -1
	end
	local board = state.board
	board:sync(false)
	state.lastGrid = board.grid
	local detected = detectMineCount(boardFolder)
	local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
	local position = root and root.Position or (workspace.CurrentCamera and workspace.CurrentCamera.CFrame.Position)
	local boardChanged = board.revision ~= lastSolvedRev or solveEpoch ~= (state.lastEpoch or -1)
	if boardChanged then
		lastSolvedRev = board.revision
		state.lastEpoch = solveEpoch
		local result, clueTiles, clueCount, cacheHit = solveBoard(board, detected)
		lastResult, lastClueTiles, lastClueCount, lastCacheHit = result, clueTiles, clueCount, cacheHit
		if cacheHit then state.analytics.cacheHits += 1 end
		local audit = getAudit(board, detected, result)
		local ctx = refreshVisuals(board, result, clueTiles, clueCount, audit, position)
		lastCtx = ctx
		state.analytics.wrongFlagsSeen = math.max(state.analytics.wrongFlagsSeen, ctx.wrongFlags)
		-- route plan
		if settings.autoOpen and settings.routePlan and #ctx.safeTiles > 0 then
			local startTile = board:cellOf(root)
			local safeList = {}
			for _, e in ipairs(ctx.safeTiles) do table.insert(safeList, e.tile) end
			state.route = planRoute(board, startTile, safeList)
		else
			state.route = nil
		end
		-- minimap recolor on change only
		if settings.minimap then mmBuild(board, result.probs, result.estimated) end
		-- statuses
		local totalMines = detected or (if settings.mines > 0 then settings.mines else nil)
		local minesLine = if totalMines then (" | %d/%d mines flagged"):format(ctx.flaggedCount, totalMines) else ""
		local stats = result.stats
		local seaLine = if stats.seaRisk then
			("\nOpen-area risk: %s%.0f%%"):format(if stats.seaEstimated or stats.globalMixed then "~" else "", stats.seaRisk * 100) else ""
		setTextSafe(solverStatus, ("Solve: %.1f ms%s | rounds %d | derived %d\nComponents: %d (%d approx, %d BP, %d cached) | groups %d | nodes %d\nSolutions: %.0f | Mode: %s%s%s"):format(
			stats.ms or 0, if cacheHit then " (cache)" else "", stats.rounds or 0, stats.derived or 0,
			stats.components or 0, stats.approx or 0, stats.bp or 0, stats.compCacheHits or 0,
			stats.groups or 0, stats.nodes or 0, stats.solutions or 0,
			if stats.globalUsed then (if stats.globalMixed then "mixed + global count" else "exact + global mine count")
			elseif stats.approx > 0 then "mixed (approx)" else "exact per-component",
			seaLine,
			if stats.mineMismatch then "\nMine count mismatch — check the slider." else ""))
		state.lastBaseMessage = ("%d safe | %d mines | %d 50/50 | %.0f%% open%s%s"):format(
			ctx.counts.safe, ctx.counts.bomb, ctx.counts.half,
			if #board.tiles > 0 then ctx.revealed / #board.tiles * 100 else 0,
			minesLine, ctx.nextMove)
	end
	-- automation every tick (cheap, cached ctx)
	local flagStatus, openStatus = "Off", "Off"
	if lastCtx and lastResult then
		flagStatus, openStatus = automationTick(board, lastCtx, detected)
	end
	-- fade throttle
	local now = os.clock()
	if settings.espFade and now - lastFadeAt > 0.3 then
		if not lastFadePos or (position - lastFadePos).Magnitude > 2 then
			lastFadeAt, lastFadePos = now, position
			for part, entry in pairs(markers) do
				if position then
					local d = (position - part.Position).Magnitude
					entry.adorn.Transparency = entry.base + math.clamp((d - settings.fadeRange) / settings.fadeRange, 0, 0.55)
				end
			end
		end
	end
	-- inspector throttle
	if settings.inspector and now - lastInspectorAt > 0.1 then
		lastInspectorAt = now
		updateInspector(board, lastResult)
	elseif state.inspectorText then
		state.inspectorText.Visible = false
	end
	-- minimap target
	local mm = state.mm
	if mm and settings.minimap and lastCtx then
		local rt = lastCtx.routeTile
		if rt and mm.x0 then
			mm.target.Visible = true
			mm.target.Position = Vector2.new(mm.x0 + (rt.x - mm.minX) * mm.scale, mm.y0 + (rt.z - mm.minZ) * mm.scale)
			mm.target.Size = Vector2.new(mm.scale - 1, mm.scale - 1)
		else
			mm.target.Visible = false
		end
	end
	updateTopDown(board)
	-- status text (1 Hz-ish via change)
	state.scans += 1
	local msg = (state.lastBaseMessage or "") .. ("\nFlag: %s | Open: %s"):format(flagStatus, openStatus)
	if notifyMsg and now < notifyUntil then msg ..= "\n» " .. notifyMsg end
	if perfReduced then msg ..= "\n[perf guard active]" end
	setTextSafe(status, msg)
	setTextSafe(autoStatus, ("Flags: %d | Opens: %d | Guesses: %d | Unflagged: %d | Cleared: %d\n%s\n%s"):format(
		state.flagsPlaced, state.tilesOpened, state.guesses, state.unflagged, state.boardsSolved, flagStatus, openStatus))
	-- analytics 1 Hz
	if now - lastAnalyticsAt > 1 then
		lastAnalyticsAt = now
		local a = state.analytics
		local avg = if a.solves > 0 then a.solveMsSum / a.solves else 0
		setTextSafe(analyticsText, ("Uptime: %.0f s | Solves: %d (%.1f ms avg, %.1f max)\nCache: %d board / %d comp | Expected deaths: %.2f\nWrong flags seen: %d | Flags: %d | Opens: %d | Guesses: %d"):format(
			now - a.startedAt, a.solves, avg, a.solveMsMax, a.cacheHits, a.compCacheHits,
			a.expectedDeaths, a.wrongFlagsSeen, state.flagsPlaced, state.tilesOpened, state.guesses))
	end
	-- anti-AFK
	if settings.antiAfk and now - (state.lastAfk or 0) > 60 then
		state.lastAfk = now
		pcall(function()
			local vu = game:GetService("VirtualUser")
			vu:ClickButton2(Vector2.new())
		end)
	end
end

----------------------------------------------------------------------
-- 11. Render loop (pulse only pulsing entries, minimap dot, perf guard)
----------------------------------------------------------------------
renderConn = RunService.RenderStepped:Connect(function(dt)
	if not state.alive then return end
	local t = os.clock()
	if settings.pulse and not perfReduced then
		local a = 0.12 * (0.5 + 0.5 * math.sin(t * 5))
		for _, entry in ipairs(pulseList) do
			if entry.adorn.Adornee then
				entry.adorn.Transparency = math.clamp(entry.base + a, 0, 1)
			end
		end
	end
	local mm = state.mm
	if mm and settings.minimap then
		local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
		local grid = state.lastGrid
		if root and grid and mm.x0 then
			local x = math.round((root.Position.X - grid.rawMinX) / grid.cellX)
			local z = math.round((root.Position.Z - grid.rawMinZ) / grid.cellZ)
			mm.player.Position = Vector2.new(mm.x0 + (x - mm.minX) * mm.scale + mm.scale / 2, mm.y0 + (z - mm.minZ) * mm.scale + mm.scale / 2)
			mm.player.Radius = math.max(2, mm.scale * 0.3)
			mm.player.Visible = true
		else
			mm.player.Visible = false
		end
	end
	-- performance guard
	if settings.perfGuard then
		perfEMA = perfEMA * 0.95 + dt * 0.05
		if perfEMA > 0.045 then
			if not perfLowSince then perfLowSince = t end
			if t - perfLowSince > 2 and not perfReduced then
				perfReduced = true
				bump()
			end
		else
			perfLowSince = nil
			if perfReduced and perfEMA < 0.025 then
				perfReduced = false
				bump()
			end
		end
	end
end)

----------------------------------------------------------------------
-- 12. Heartbeat (adaptive)
----------------------------------------------------------------------
task.spawn(function()
	while state.alive and not window.unloaded do
		local okStep, err = pcall(step)
		if not okStep and state.alive then
			pcall(function() setTextSafe(status, "Error: " .. tostring(err)) end)
			task.wait(1)
		end
		local interval
		if not state.board then
			interval = 0.5
		elseif settings.auto or settings.autoOpen then
			interval = 0.05
		else
			interval = 0.2
		end
		task.wait(interval)
	end
	state.cleanup()
end)

return "bebebebe v5"
