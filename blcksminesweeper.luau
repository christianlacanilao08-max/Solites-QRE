-- bLockerman's Minesweeper — Solver v4
-- Exact symmetry-group engine + derived-constraint propagation + BP fallback + global mine-count probabilities.
-- Upgraded ESP (pulse/fade/beam/minimap/clue-audit/50-50 links), safe-walk autopilot, audited flags, risk-capped guesses.

local Players = game:GetService("Players")
local Teams = game:GetService("Teams")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local player = Players.LocalPlayer
assert(game.GameId == 3047037061, "This script is for bLockerman's Minesweeper.")

----------------------------------------------------------------------
-- Solver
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

    local IDENTITY = {off = 0, arr = {1}}

    function Solver.solve(input)
        local t0 = os.clock()
        local deadline = t0 + (input.timeMs or 60) / 1000
        local clues = input.clues
        local known, probs, estimated = {}, {}, {}
        local conflicts = {}
        local stats = {nodes = 0, solutions = 0, components = 0, approx = 0, derived = 0, rounds = 0,
            groups = 0, bp = 0, globalUsed = false, mineMismatch = false}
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
            local key = table.concat(list, ";")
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
            local ok, bad = addConstraint(list, clue.count, {[index] = true})
            if not ok then return fail(bad) end
        end
        local originalCount = #pool

        -- fixpoint: trivial assignments + subset/overlap derivations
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

            for _, small in ipairs(residuals) do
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
                                local ok, bad = addConstraint(l, need, merged)
                                if not ok then return fail(bad) end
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

        -- residual edges from the FULL pool (originals + derived) for stronger propagation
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

        -- connected components, smallest first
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

        -- damped sum-product belief propagation (estimate only, for oversized regions)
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

        local compData = {}
        for _, ids in ipairs(components) do
            if #ids > (input.maxComponent or 80) or nodeBudget <= 0 or os.clock() >= deadline then
                stats.approx += 1
                local bp = bpEstimate(ids, input.prior)
                if bp then
                    for id, p in pairs(bp) do probs[id] = p; estimated[id] = true end
                    stats.bp += 1
                else
                    localDensity(ids)
                end
                continue
            end

            -- symmetry groups: tiles with identical clue membership are interchangeable
            local groupMap, groups = {}, {}
            for _, id in ipairs(ids) do
                local sig = {}
                for _, e in ipairs(frontier[id]) do table.insert(sig, tostring(e.idx)) end
                table.sort(sig)
                local key = table.concat(sig, ";")
                local g = groupMap[key]
                if not g then
                    g = {ids = {}, edges = {}, size = 0, comb = {}}
                    local eset = {}
                    for _, e in ipairs(frontier[id]) do
                        if not eset[e] then eset[e] = true; table.insert(g.edges, e) end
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

            -- greedy order: maximize links to already-ordered groups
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
                local ok = true
                for _, e in ipairs(g.edges) do
                    e.used += k
                    e.left -= g.size
                    if e.used > e.need or e.used + e.left < e.need then ok = false end
                    if ok and e.left > 0 then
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
                return ok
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
                local tileJoint = {}
                for gi, g in ipairs(groups) do
                    local j = joint[gi] or {}
                    local sum = 0
                    for _, v in pairs(j) do sum += v end
                    for _, id in ipairs(g.ids) do
                        probs[id] = sum / totalW
                        tileJoint[id] = j
                    end
                end
                table.insert(compData, {ids = ids, hist = hist, joint = tileJoint, minK = minK, maxK = maxK})
            end
        end

        -- sea + global mine-count integration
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
            elseif stats.approx == 0 and (#compData > 0 or #seaIds > 0) then
                local dists = {}
                local sumMin, sumMax = 0, 0
                for i, c in ipairs(compData) do
                    local arr = {}
                    for k = c.minK, c.maxK do arr[k - c.minK + 1] = c.hist[k] or 0 end
                    dists[i] = {off = c.minK, arr = normalize(arr)}
                    sumMin += c.minK
                    sumMax += c.maxK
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
                                        estimated[id] = nil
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
                                for _, id in ipairs(seaIds) do probs[id] = seaRisk; estimated[id] = nil end
                            end
                        end
                        stats.globalUsed = true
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

        -- 50/50 pair detection (exactly-one-of-two, both at 0.5)
        local pairs5050, seenPair = {}, {}
        for _, c in ipairs(pool) do
            if c.n == 2 and c.need == 1 then
                local a, b = c.list[1], c.list[2]
                local key = a .. "|" .. b
                if not seenPair[key] and known[a] == nil and known[b] == nil
                    and probs[a] and probs[b]
                    and math.abs(probs[a] - 0.5) < 1e-9 and math.abs(probs[b] - 0.5) < 1e-9
                    and not estimated[a] and not estimated[b] then
                    seenPair[key] = true
                    table.insert(pairs5050, {a, b})
                end
            end
        end

        stats.ms = (os.clock() - t0) * 1000
        stats.seaRisk = seaRisk
        return {ok = true, probs = probs, estimated = estimated, conflicts = {}, stats = stats, pairs = pairs5050}
    end
end

----------------------------------------------------------------------
-- State / UI shell
----------------------------------------------------------------------
local environment = getgenv()
local resumedSettings = environment.MinesweeperESPReloadSettings
environment.MinesweeperESPReloadSettings = nil
local resumedStats = environment.MinesweeperESPReloadStats
environment.MinesweeperESPReloadStats = nil
local previous = environment.MinesweeperESP
if previous then previous.cleanup() end
local state = {alive = true, scans = 0, flagsPlaced = 0, tilesOpened = 0, guesses = 0, boardsSolved = 0, unflagged = 0}
if resumedStats then
    for k, v in pairs(resumedStats) do if type(v) == "number" then state[k] = v end end
end
environment.MinesweeperESP = state

local overlay = Instance.new("Folder")
overlay.Name = "MinesweeperMarkers"
overlay.Parent = workspace
local window, settings, renderConn
local drawingLib
pcall(function() drawingLib = Drawing end)

function state.cleanup()
    if not state.alive then return end
    state.alive = false
    if state.frozenRoot then pcall(function() state.frozenRoot.Anchored = false end) end
    if renderConn then pcall(function() renderConn:Disconnect() end) end
    if state.mm then
        for _, o in pairs(state.mm.objects) do
            pcall(function() o.sq:Remove() end)
            if o.txt then pcall(function() o.txt:Remove() end) end
        end
        pcall(function() state.mm.player:Remove() end)
        pcall(function() state.mm.target:Remove() end)
        state.mm = nil
    end
    if settings then
        environment.MinesweeperESPReloadSettings = settings
        environment.MinesweeperESPReloadStats = {
            flagsPlaced = state.flagsPlaced, tilesOpened = state.tilesOpened,
            guesses = state.guesses, boardsSolved = state.boardsSolved, unflagged = state.unflagged,
        }
    end
    overlay:Destroy()
    if window and not window.unloaded then window:Unload() end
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
window = rayfield:CreateWindow({name = "Supjew Hub", subtitle = "Minesweeper solver", sidebarLayout = true})
local boardTab = window:CreateTab({name = "Board"})
local solverTab = window:CreateTab({name = "Solver"})
local autoTab = window:CreateTab({name = "Automation"})
local visualTab = window:CreateTab({name = "Visuals"})

settings = {
    safe = true, bomb = true, half = true, suggest = true,
    auto = false, radius = 20, delayMs = 100,
    labels = false, labelRange = 45, labelAll = false, heatmap = false, wrongflag = true, conflict = true,
    trustFlags = true, mines = 0, solveMs = 60, maxComp = 80, seaGuess = true, smartGuess = true, deepSolve = false,
    autoOpen = false, teleport = false, openDelay = 250, autoGuess = false, maxGuessRisk = 40, freeze = false,
    guessCooldown = 2, safeWalk = true, autoUnflag = false,
    pulse = true, beam = true, clueAudit = false, espFade = false, fadeRange = 60,
    minimap = false, minimapScale = 8, pairEsp = true,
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

local colors = {
    safe = Color3.fromRGB(64, 236, 117),
    bomb = Color3.fromRGB(255, 70, 85),
    half = Color3.fromRGB(255, 208, 66),
    suggest = Color3.fromRGB(79, 180, 255),
    wrong = Color3.fromRGB(236, 64, 236),
    conflict = Color3.fromRGB(255, 140, 40),
    ok = Color3.fromRGB(90, 200, 120),
    over = Color3.fromRGB(255, 90, 90),
}
local function riskColor(p)
    if p <= 0.5 then return colors.safe:Lerp(colors.half, p * 2) end
    return colors.half:Lerp(colors.bomb, (p - 0.5) * 2)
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
local function bump() solveEpoch += 1 end

local status = boardTab:CreateText({name = "Board status", text = "Reading the board."})
for _, option in ipairs({{"safe", "Safe ESP"}, {"bomb", "Bomb ESP"}, {"half", "50/50 ESP"}, {"suggest", "Show a guess when stuck"}}) do
    toggle(boardTab, option[1], option[2])
end
boardTab:CreateButton({name = "Copy board dump", callback = function()
    if state.dump and setclipboard then
        pcall(setclipboard, state.dump)
        setTextSafe(status, "Board copied to clipboard.")
    end
end})
boardTab:CreateButton({name = "Reset session stats", callback = function()
    state.flagsPlaced, state.tilesOpened, state.guesses, state.boardsSolved, state.unflagged = 0, 0, 0, 0, 0
end})
boardTab:CreateButton({name = "Unload", callback = state.cleanup})

toggle(solverTab, "trustFlags", "Trust flags as mines (auto-audited)", nil, bump)
toggle(solverTab, "seaGuess", "Estimate open-area risk for guesses", nil, bump)
toggle(solverTab, "smartGuess", "Smart guess ranking (info + exactness)", nil, bump)
toggle(solverTab, "deepSolve", "Deep solve (bigger budgets, slower)", nil, bump)
slider(solverTab, "mines", "Total mines (0 = auto / unknown)", {0, 999}, 1, " mines", bump)
slider(solverTab, "solveMs", "Solver time budget", {10, 250}, 5, " ms", bump)
slider(solverTab, "maxComp", "Max exact component size", {24, 160}, 4, " tiles", bump)
local solverStatus = solverTab:CreateText({name = "Solver stats", text = "Idle."})
solverTab:CreateButton({name = "Re-solve now", callback = bump})

toggle(autoTab, "auto", "Auto-flag mines", true)
slider(autoTab, "radius", "Auto-flag range", {1, 31}, 1, " studs")
slider(autoTab, "delayMs", "Auto-flag delay", {50, 1000}, 10, " ms")
toggle(autoTab, "autoOpen", "Auto-open safe tiles", true, function(v)
    if not v and state.frozenRoot then
        pcall(function() state.frozenRoot.Anchored = false end)
        state.frozenRoot = nil
    end
    state.walk = nil
end)
toggle(autoTab, "teleport", "Teleport mode (instant, rage)", true)
toggle(autoTab, "safeWalk", "Safe walk paths (revealed tiles only)", true)
toggle(autoTab, "freeze", "Freeze character between moves (safety)", true)
slider(autoTab, "openDelay", "Auto-open / teleport delay", {50, 1500}, 25, " ms")
toggle(autoTab, "autoGuess", "Auto-guess when stuck", true)
slider(autoTab, "maxGuessRisk", "Max auto-guess risk", {5, 95}, 5, " %")
slider(autoTab, "guessCooldown", "Guess cooldown", {0.5, 10}, 0.5, " s")
toggle(autoTab, "autoUnflag", "Auto-unflag wrong flags (experimental)", true)
local autoStatus = autoTab:CreateText({name = "Automation status", text = "Off."})

toggle(visualTab, "heatmap", "Risk heatmap (all tiles)")
toggle(visualTab, "labels", "Probability labels")
toggle(visualTab, "labelAll", "Labels include 0% / 100% tiles")
slider(visualTab, "labelRange", "Label range", {10, 120}, 5, " studs")
toggle(visualTab, "wrongflag", "Wrong-flag ESP")
toggle(visualTab, "conflict", "Conflicting-clue ESP")
toggle(visualTab, "clueAudit", "Clue satisfaction audit (green/red)")
toggle(visualTab, "pairEsp", "50/50 link beams")
toggle(visualTab, "pulse", "Pulse guess / route markers")
toggle(visualTab, "beam", "Route beam to next target")
toggle(visualTab, "espFade", "Distance fade")
slider(visualTab, "fadeRange", "Fade range", {20, 160}, 5, " studs")
toggle(visualTab, "minimap", "Minimap (needs Drawing support)", nil, function(v)
    if not v and state.mm then
        for _, o in pairs(state.mm.objects) do
            pcall(function() o.sq:Remove() end)
            if o.txt then pcall(function() o.txt:Remove() end) end
        end
        pcall(function() state.mm.player:Remove() end)
        pcall(function() state.mm.target:Remove() end)
        state.mm = nil
    end
end)
slider(visualTab, "minimapScale", "Minimap tile size", {4, 16}, 1, " px")

----------------------------------------------------------------------
-- Board reading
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

local function tileId(x, z)
    return tostring(x) .. "," .. tostring(z)
end

local function readBoard(parts)
    local children = {}
    local sizesX, sizesZ = {}, {}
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
    rawMinX = rawMinX or 0
    rawMinZ = rawMinZ or 0

    local tiles, occupied, revealed = {}, 0, 0
    local hiddenIds, sigParts = {}, {}
    local minX, maxX, minZ, maxZ
    for _, part in ipairs(children) do
        local x = math.round((part.Position.X - rawMinX) / cellX)
        local z = math.round((part.Position.Z - rawMinZ) / cellZ)
        local number, flagged, mine = readTile(part)
        local id = tileId(x, z)
        tiles[id] = {part = part, x = x, z = z, number = number, flagged = flagged, mine = mine, revealedNeighbors = 0}
        occupied += 1
        if number ~= nil then
            revealed += 1
        elseif not mine then
            table.insert(hiddenIds, id)
        end
        if not minX or x < minX then minX = x end
        if not maxX or x > maxX then maxX = x end
        if not minZ or z < minZ then minZ = z end
        if not maxZ or z > maxZ then maxZ = z end
        table.insert(sigParts, id .. ":" .. (if number ~= nil then tostring(number) elseif mine then "M" elseif flagged then "F" else "?"))
    end
    for _, tile in pairs(tiles) do
        local n = 0
        for dx = -1, 1 do
            for dz = -1, 1 do
                if dx ~= 0 or dz ~= 0 then
                    local nb = tiles[tileId(tile.x + dx, tile.z + dz)]
                    if nb and nb.number ~= nil then n += 1 end
                end
            end
        end
        tile.revealedNeighbors = n
    end
    table.sort(sigParts)
    return tiles, occupied, revealed, hiddenIds, table.concat(sigParts, "|"),
        {minX = minX, maxX = maxX, minZ = minZ, maxZ = maxZ,
         rawMinX = rawMinX, rawMinZ = rawMinZ, cellX = cellX, cellZ = cellZ}
end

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
local auditKey, auditResult
local function solveBoard(parts, tiles, signature, hiddenIds, detected)
    local totalMines = detected or (if settings.mines > 0 then settings.mines else nil)
    local deep = settings.deepSolve
    local key = signature .. "|" .. solveEpoch .. "|" .. (totalMines or 0) .. "|" .. (deep and "D" or "N")
    if cachedKey == key then return cachedResult, cachedClueTiles, cachedClueCount, true end

    local clues, clueTiles = {}, {}
    for _, tile in pairs(tiles) do
        if tile.number == nil then continue end
        local ids = {}
        for dx = -1, 1 do
            for dz = -1, 1 do
                local id = tileId(tile.x + dx, tile.z + dz)
                local neighbor = tiles[id]
                if neighbor and neighbor.number == nil and not neighbor.mine then table.insert(ids, id) end
            end
        end
        table.insert(clues, {ids = ids, count = tile.number})
        table.insert(clueTiles, tile)
    end
    local forced
    if settings.trustFlags then
        forced = {}
        for id, tile in pairs(tiles) do
            if tile.number == nil and (tile.flagged or tile.mine) then forced[id] = 1 end
        end
    end
    local prior = if totalMines and #hiddenIds > 0 then math.clamp(totalMines / #hiddenIds, 0.05, 0.95) else 0.5
    local input = {clues = clues, allIds = hiddenIds, forced = forced, totalMines = totalMines,
        timeMs = settings.solveMs * (if deep then 2 else 1),
        maxComponent = math.floor(settings.maxComp * (if deep then 1.5 else 1)),
        nodeBudget = if deep then 650000 else 260000,
        estimateSea = settings.seaGuess, prior = prior}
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
    return result, clueTiles, #clues, false
end

local function getAudit(tiles, signature, hiddenIds, detected, mainResult)
    if not settings.trustFlags then return mainResult end
    if not (settings.wrongflag or settings.autoUnflag) then return mainResult end
    local hasFlag = false
    for _, tile in pairs(tiles) do
        if tile.flagged then hasFlag = true; break end
    end
    if not hasFlag then return mainResult end
    local totalMines = detected or (if settings.mines > 0 then settings.mines else nil)
    local key = signature .. "|" .. solveEpoch .. "|" .. (totalMines or 0) .. "|audit"
    if auditKey == key then return auditResult end
    local clues = {}
    for _, tile in pairs(tiles) do
        if tile.number ~= nil then
            local ids = {}
            for dx = -1, 1 do
                for dz = -1, 1 do
                    local nb = tiles[tileId(tile.x + dx, tile.z + dz)]
                    if nb and nb.number == nil and not nb.mine then table.insert(ids, tileId(tile.x + dx, tile.z + dz)) end
                end
            end
            table.insert(clues, {ids = ids, count = tile.number})
        end
    end
    local res = Solver.solve({clues = clues, allIds = hiddenIds, totalMines = totalMines,
        timeMs = settings.solveMs, maxComponent = settings.maxComp, estimateSea = false})
    auditKey, auditResult = key, res
    return res
end

----------------------------------------------------------------------
-- Flag remote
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

----------------------------------------------------------------------
-- Visuals
----------------------------------------------------------------------
local markers, labels, pairBeams = {}, {}, {}
local route = Instance.new("BillboardGui")
route.Name = "NextTile"
route.Size = UDim2.fromOffset(120, 28)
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

local function showMarker(tile, color, transparency, active, pulse)
    local part = tile.part
    local entry = markers[part]
    if not entry then
        local marker = Instance.new("BoxHandleAdornment")
        marker.Adornee = part
        marker.Size = Vector3.new(part.Size.X * 0.92, 0.08, part.Size.Z * 0.92)
        marker.CFrame = CFrame.new(0, part.Size.Y / 2 + 0.08, 0)
        marker.ZIndex = 3
        marker.AlwaysOnTop = true
        marker.Parent = overlay
        entry = {adorn = marker, base = transparency, pulse = false}
        markers[part] = entry
    end
    entry.adorn.Color3 = color
    entry.base = transparency
    entry.pulse = pulse or false
    if not pulse then entry.adorn.Transparency = transparency end
    active[part] = true
end

local function showLabel(tile, text, color, active)
    local part = tile.part
    local entry = labels[part]
    if not entry then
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
        entry = {gui = gui, label = label}
        labels[part] = entry
    end
    entry.gui.Adornee = part
    entry.gui.Enabled = true
    entry.label.Text = text
    entry.label.TextColor3 = color
    active[part] = true
end

function setTextSafe(element, message)
    if element and element.text ~= message then pcall(function() element:Set(message) end) end
end
local function setText(element, message) setTextSafe(element, message) end

-- Minimap (Drawing)
local numberColors = {
    Color3.fromRGB(90, 160, 255), Color3.fromRGB(90, 220, 120), Color3.fromRGB(255, 100, 100),
    Color3.fromRGB(150, 120, 255), Color3.fromRGB(255, 140, 60), Color3.fromRGB(80, 220, 220),
    Color3.fromRGB(230, 230, 230), Color3.fromRGB(170, 170, 170),
}
local function mmEnsure()
    if not drawingLib or not drawingLib.new then return nil end
    if state.mm then return state.mm end
    local okc, mm = pcall(function()
        return {objects = {}, player = drawingLib.new("Circle"), target = drawingLib.new("Square"), key = nil}
    end)
    if not okc then return nil end
    mm.player.Filled = true
    mm.player.Color = Color3.fromRGB(255, 255, 255)
    mm.player.Transparency = 0.9
    mm.target.Filled = false
    mm.target.Thickness = 2
    mm.target.Color = colors.suggest
    mm.target.Visible = false
    state.mm = mm
    return mm
end
local function mmBuild(tiles, probs, estimated, bounds)
    local mm = mmEnsure()
    if not mm or not bounds.minX then return end
    local count = 0
    for _ in pairs(tiles) do count += 1 end
    if count > 1600 then return end
    local scale = settings.minimapScale
    local key = tostring(scale) .. "|" .. (bounds.maxX - bounds.minX) .. "|" .. (bounds.maxZ - bounds.minZ)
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
        for id, tile in pairs(tiles) do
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
            if okc then mm.objects[id] = obj end
        end
    end
    for id, tile in pairs(tiles) do
        local obj = mm.objects[id]
        if obj then
            local c
            if tile.number ~= nil then
                c = Color3.fromRGB(38, 42, 50)
            elseif tile.mine then
                c = colors.bomb
            elseif tile.flagged then
                c = Color3.fromRGB(210, 210, 220)
            else
                local p = probs[id]
                c = if p ~= nil then riskColor(p) else Color3.fromRGB(70, 74, 82)
            end
            obj.sq.Color = c
        end
    end
end

----------------------------------------------------------------------
-- Automation helpers
----------------------------------------------------------------------
local cooldowns = setmetatable({}, {__mode = "k"})
local pendingFlag, pendingOpen, pendingUnflag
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

local function cellOf(root, grid)
    if not root or not grid then return nil end
    local x = math.round((root.Position.X - grid.rawMinX) / grid.cellX)
    local z = math.round((root.Position.Z - grid.rawMinZ) / grid.cellZ)
    return tileId(x, z)
end

-- BFS over revealed tiles (4-connected) to a tile orthogonally adjacent to target
local function walkPath(tiles, startId, target)
    local start = tiles[startId]
    if not start or start.number == nil then return nil end
    local goal = {}
    for _, d in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
        goal[tileId(target.x + d[1], target.z + d[2])] = true
    end
    if goal[startId] then return {} end
    local prev, queue, head = {[startId] = false}, {startId}, 1
    local found
    while head <= #queue do
        local cur = queue[head]; head += 1
        local tile = tiles[cur]
        for _, d in ipairs({{1, 0}, {-1, 0}, {0, 1}, {0, -1}}) do
            local nid = tileId(tile.x + d[1], tile.z + d[2])
            if prev[nid] == nil then
                local nb = tiles[nid]
                if nb and nb.number ~= nil then
                    prev[nid] = cur
                    if goal[nid] then found = nid; break end
                    table.insert(queue, nid)
                end
            end
        end
        if found then break end
    end
    if not found then return nil end
    local path, cur = {}, found
    while cur do
        table.insert(path, 1, tiles[cur].part)
        cur = prev[cur]
    end
    table.remove(path, 1) -- drop start tile
    return path
end

----------------------------------------------------------------------
-- Main update
----------------------------------------------------------------------
local function update()
    local board = workspace:FindFirstChild("Flag")
    local parts = board and board:FindFirstChild("Parts")
    if not parts then
        for _, entry in pairs(markers) do entry.adorn:Destroy() end
        table.clear(markers)
        for _, entry in pairs(labels) do entry.gui:Destroy() end
        table.clear(labels)
        for _, b in pairs(pairBeams) do b.pa:Destroy(); b.pb:Destroy() end
        table.clear(pairBeams)
        route.Enabled = false
        routeBeam.beam.Enabled = false
        setText(status, "Waiting for the board.")
        return
    end
    local tiles, count, revealed, hiddenIds, signature, bounds = readBoard(parts)
    local detected = detectMineCount(board)
    local result, clueTiles, clueCount, cacheHit = solveBoard(parts, tiles, signature, hiddenIds, detected)
    local probs, estimated = result.probs, result.estimated
    local valid = result.ok
    local stats = result.stats
    local audit = getAudit(tiles, signature, hiddenIds, detected, result)

    local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
    local humanoid = getHumanoid()
    local playing = player.Team ~= nil and player.Team == Teams:FindFirstChild("Playing")
    local alive = humanoid and humanoid.Health > 0
    local eligible = playing and root and alive
    local flagEligible = eligible and not (flagless and flagless:IsA("BoolValue") and flagless.Value)
    local now = os.clock()
    local position = root and root.Position or (workspace.CurrentCamera and workspace.CurrentCamera.CFrame.Position)

    -- resolve pending actions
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
            if pendingOpen.guess then state.guesses += 1 else state.tilesOpened += 1 end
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

    local counts = {safe = 0, bomb = 0, half = 0}
    local active, labelActive = {}, {}
    local flagCandidate, flagDistance
    local openableSafe, flaggedSafe, wrongFlags = 0, 0, 0
    local nearestSafe, safeDistance, nearestFlaggedSafe, flaggedSafeDistance
    local nearestWrong, wrongDistance
    local guess, guessRisk, guessDistance, guessEstimated, guessInfo, guessPair
    local flaggedCount, hiddenCount = 0, 0
    local allHiddenMines = revealed > 0
    local safeTiles = {}
    local pairSet = {}
    if result.pairs then
        for _, pr in ipairs(result.pairs) do pairSet[pr[1]] = true; pairSet[pr[2]] = true end
    end

    local function fade(base, distance)
        if settings.espFade and distance and settings.fadeRange > 0 then
            return base + math.clamp((distance - settings.fadeRange) / settings.fadeRange, 0, 0.55)
        end
        return base
    end

    for id, tile in pairs(tiles) do
        if tile.number ~= nil then
            -- clue satisfaction audit
            if settings.clueAudit and tile.number > 0 then
                local fc = 0
                for dx = -1, 1 do
                    for dz = -1, 1 do
                        if dx ~= 0 or dz ~= 0 then
                            local nb = tiles[tileId(tile.x + dx, tile.z + dz)]
                            if nb and (nb.flagged or nb.mine) then fc += 1 end
                        end
                    end
                end
                if fc == tile.number then
                    showMarker(tile, colors.ok, 0.62, active, false)
                elseif fc > tile.number then
                    showMarker(tile, colors.over, 0.4, active, false)
                end
            end
            continue
        end
        if tile.mine then continue end
        hiddenCount += 1
        if tile.flagged then flaggedCount += 1 end
        local risk = probs[id]
        local isEstimate = estimated[id] == true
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
        local wrong = tile.flagged and audit.ok and audit.probs[id] == 0 and not audit.estimated[id]
        if wrong then
            wrongFlags += 1
            if settings.wrongflag then showMarker(tile, colors.wrong, fade(0.25, distance), active, false) end
            if distance and (not wrongDistance or distance < wrongDistance) then
                nearestWrong, wrongDistance = tile, distance
            end
        end

        if key == "safe" and not tile.flagged then
            openableSafe += 1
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

        if not wrong then
            if settings.heatmap and risk ~= nil then
                showMarker(tile, riskColor(risk), fade(if exact and (risk == 0 or risk == 1) then 0.3 else 0.5, distance), active, false)
            elseif key and settings[key] and (not tile.flagged or key == "safe") then
                showMarker(tile, colors[key], fade(if key == "safe" and tile.flagged then 0.18 else 0.38, distance), active, false)
            end
        end

        if settings.labels and risk ~= nil and distance and distance <= settings.labelRange then
            if (risk > 0 and risk < 1) or settings.labelAll then
                local text = (if isEstimate then "~" else "") .. string.format("%.0f%%", risk * 100)
                if pairSet[id] and math.abs(risk - 0.5) < 1e-9 then text ..= " ½" end
                showLabel(tile, text, riskColor(risk), labelActive)
            end
        end

        if tile.flagged or not position then continue end
        if key == "bomb" and flagEligible and (cooldowns[tile.part] or 0) < now then
            if distance <= settings.radius and (not flagDistance or distance < flagDistance) then
                flagCandidate, flagDistance = tile.part, distance
            end
        end
        if risk ~= nil and risk > 0 and risk < 1 and settings.suggest and valid and position then
            local info = tile.revealedNeighbors
            local isPair = pairSet[id] == true
            local better
            if not guess then
                better = true
            elseif risk < guessRisk - 1e-9 then
                better = true
            elseif math.abs(risk - guessRisk) < 1e-9 then
                if settings.smartGuess then
                    if (not isEstimate) ~= (not guessEstimated) then
                        better = not isEstimate
                    elseif isPair ~= guessPair then
                        better = not isPair
                    elseif info ~= guessInfo then
                        better = info > guessInfo
                    else
                        better = distance < (guessDistance or math.huge)
                    end
                else
                    better = distance < (guessDistance or math.huge)
                end
            end
            if better then
                guess, guessRisk, guessDistance, guessEstimated, guessInfo, guessPair =
                    tile, risk, distance, isEstimate, info, isPair
            end
        end
    end

    -- 50/50 link beams
    local pairActive = {}
    if settings.pairEsp and result.pairs then
        local shown = 0
        for _, pr in ipairs(result.pairs) do
            if shown >= 12 then break end
            local ta, tb = tiles[pr[1]], tiles[pr[2]]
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

    -- conflicting clues
    if valid == false and settings.conflict then
        for index in pairs(result.conflicts) do
            local tile = clueTiles[index]
            if tile then showMarker(tile, colors.conflict, 0.25, active, false) end
        end
    end

    -- first-click corner hint
    local firstClick
    if valid and clueCount == 0 and count > 0 and settings.suggest and bounds.minX then
        local bestScore
        for _, tile in pairs(tiles) do
            if tile.number ~= nil or tile.flagged or tile.mine then continue end
            local cx = math.min(math.abs(tile.x - bounds.minX), math.abs(tile.x - bounds.maxX))
            local cz = math.min(math.abs(tile.z - bounds.minZ), math.abs(tile.z - bounds.maxZ))
            local score = cx + cz
            if not bestScore or score < bestScore then
                firstClick, bestScore = tile, score
            end
        end
    end

    local cleared = valid and revealed > 0 and hiddenCount > 0 and allHiddenMines
    if cleared and not lastCleared then state.boardsSolved += 1 end
    lastCleared = cleared

    -- route + next move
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
            showMarker(firstClick, colors.suggest, 0.35, active, settings.pulse)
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
    elseif guess then
        showMarker(guess, colors.suggest, 0.35, active, settings.pulse)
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
    if stats.mineMismatch then nextMove ..= "\nMine count setting does not fit the board." end

    route.Enabled = routeTile ~= nil
    route.Adornee = routeTile and routeTile.part or nil
    if routeTile then
        routeLabel.Text = routeText
        routeLabel.TextColor3 = routeColor
    end
    for part, entry in pairs(markers) do
        if not active[part] then entry.adorn:Destroy(); markers[part] = nil end
    end
    for part, entry in pairs(labels) do
        if not labelActive[part] then entry.gui:Destroy(); labels[part] = nil end
    end

    -- route beam
    if settings.beam and routeTile and root then
        routeBeam.pa.Position = root.Position
        routeBeam.pb.Position = routeTile.part.Position + Vector3.new(0, 1, 0)
        routeBeam.beam.Color = ColorSequence.new(routeColor or colors.suggest)
        routeBeam.beam.Enabled = true
    else
        routeBeam.beam.Enabled = false
    end

    -- auto-flag
    local flagStatus = "Off"
    if settings.auto then
        if not flagEligible then
            flagStatus = "Waiting until you are playing"
        elseif not placeFlag or not placeFlag:IsA("RemoteEvent") or not getFlagArgument() then
            flagStatus = "Flag control unavailable"
        else
            flagStatus = ("%d placed | %d studs | %d ms"):format(state.flagsPlaced, settings.radius, settings.delayMs)
            if flagCandidate and not pendingFlag and now - lastFlagAt >= settings.delayMs / 1000 then
                local number, flagged = readTile(flagCandidate)
                if flagCandidate.Parent == parts and number == nil and not flagged then
                    cooldowns[flagCandidate] = now + 2
                    lastFlagAt = now
                    pendingFlag = {part = flagCandidate, deadline = now + 1.5}
                    placeFlag:FireServer(flagCandidate, requestArgument, true)
                end
            end
        end
    end

    -- auto-unflag (experimental)
    if settings.autoUnflag and flagEligible and nearestWrong and placeFlag and placeFlag:IsA("RemoteEvent")
        and getFlagArgument() and not pendingUnflag and now - lastUnflagAt >= 0.4 then
        local part = nearestWrong.part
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
        elseif not valid then
            openStatus = "Paused: board inconsistent"
        else
            local mode = if settings.teleport then "teleport" else "walk"
            openStatus = ("%s | %d opened | %d guesses"):format(mode, state.tilesOpened, state.guesses)
            local target = autoTarget
            if target and (target.flagged or target.mine) then target = nil end
            if target and autoIsGuess then
                if not settings.autoGuess then
                    target = nil
                elseif guessRisk > settings.maxGuessRisk / 100 then
                    openStatus ..= (" | guess too risky (%.0f%% > %d%%)"):format(guessRisk * 100, settings.maxGuessRisk)
                    target = nil
                elseif now - lastGuessAt < settings.guessCooldown then
                    target = nil
                end
            end
            if target then
                local number, flagged, mine = readTile(target.part)
                if target.part.Parent ~= parts or number ~= nil or flagged or mine then target = nil end
            end

            local walked = false
            if target and not settings.teleport and settings.safeWalk then
                local startId = cellOf(root, bounds)
                if not state.walk or state.walk.target ~= target or state.walk.sig ~= signature then
                    local path = walkPath(tiles, startId, target)
                    if not path then
                        -- try another reachable safe tile
                        table.sort(safeTiles, function(a, b) return a.dist < b.dist end)
                        for i = 1, math.min(#safeTiles, 40) do
                            local alt = safeTiles[i].tile
                            if alt ~= target and not alt.flagged then
                                local p = walkPath(tiles, startId, alt)
                                if p then
                                    target, autoIsGuess = alt, false
                                    path = p
                                    break
                                end
                            end
                        end
                    end
                    state.walk = {target = target, path = path, idx = 1, sig = signature}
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
                            pendingOpen = {part = target.part, deadline = now + 8, guess = autoIsGuess}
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
                        pendingOpen = {part = target.part, deadline = now + 1.5, guess = autoIsGuess}
                        teleportTo(target.part, root)
                    end
                else
                    moveTo(target.part)
                    if not pendingOpen or pendingOpen.part ~= target.part then
                        if autoIsGuess then lastGuessAt = now end
                        pendingOpen = {part = target.part, deadline = now + 8, guess = autoIsGuess}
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

    -- minimap
    if settings.minimap then
        mmBuild(tiles, probs, estimated, bounds)
        local mm = state.mm
        if mm then
            if routeTile then
                mm.target.Visible = true
                mm.target.Position = Vector2.new(mm.x0 + (routeTile.x - mm.minX) * mm.scale, mm.y0 + (routeTile.z - mm.minZ) * mm.scale)
                mm.target.Size = Vector2.new(mm.scale - 1, mm.scale - 1)
            else
                mm.target.Visible = false
            end
        end
    end

    -- board dump for clipboard
    if bounds.minX then
        local lines = {}
        for z = bounds.minZ, bounds.maxZ do
            local row = {}
            for x = bounds.minX, bounds.maxX do
                local t = tiles[tileId(x, z)]
                if not t then table.insert(row, " ")
                elseif t.number ~= nil then table.insert(row, tostring(t.number))
                elseif t.mine then table.insert(row, "X")
                elseif t.flagged then table.insert(row, "F")
                else
                    local p = probs[tileId(x, z)]
                    table.insert(row, if p == nil then "?" elseif p == 0 then "." elseif p == 1 then "*" else tostring(math.floor(p * 9 + 0.5)))
                end
            end
            table.insert(lines, table.concat(row))
        end
        state.dump = table.concat(lines, "\n")
    end

    -- stats / status
    state.scans += 1
    local totalMines = detected or (if settings.mines > 0 then settings.mines else nil)
    state.last = {tiles = count, clues = clueCount, safe = counts.safe, bomb = counts.bomb, half = counts.half,
        valid = valid, flagsPlaced = state.flagsPlaced, tilesOpened = state.tilesOpened, guesses = state.guesses,
        wrongFlags = wrongFlags, mines = totalMines, cleared = cleared}

    local minesLine = if totalMines then (" | %d/%d mines flagged"):format(flaggedCount, totalMines) else ""
    local message = ("%d safe | %d mines | %d 50/50 | %.0f%% open%s\nFlag: %s | Open: %s%s"):format(
        counts.safe, counts.bomb, counts.half, if count > 0 then revealed / count * 100 else 0,
        minesLine, flagStatus, openStatus, nextMove)
    setText(status, message)

    local seaLine = if stats.seaRisk then
        ("\nOpen-area risk: %s%.0f%%"):format(if stats.seaEstimated then "~" else "", stats.seaRisk * 100) else ""
    setText(solverStatus, ("Solve: %.1f ms%s | rounds %d | derived %d\nComponents: %d (%d approx, %d BP) | groups %d | nodes %d\nSolutions: %.0f | Mode: %s%s%s"):format(
        stats.ms or 0, if cacheHit then " (cache)" else "", stats.rounds or 0, stats.derived or 0,
        stats.components or 0, stats.approx or 0, stats.bp or 0, stats.groups or 0, stats.nodes or 0,
        stats.solutions or 0,
        if stats.globalUsed then "exact + global mine count" elseif stats.approx > 0 then "mixed (approx)" else "exact per-component",
        seaLine,
        if stats.mineMismatch then "\nMine count mismatch — check the slider." else ""))
    setText(autoStatus, ("Flags: %d | Opens: %d | Guesses: %d | Unflagged: %d | Cleared: %d\n%s\n%s"):format(
        state.flagsPlaced, state.tilesOpened, state.guesses, state.unflagged, state.boardsSolved, flagStatus, openStatus))
end

----------------------------------------------------------------------
-- Render loop (pulse / beam / minimap player dot)
----------------------------------------------------------------------
renderConn = RunService.RenderStepped:Connect(function()
    if not state.alive then return end
    local t = os.clock()
    if settings.pulse then
        local a = 0.12 * (0.5 + 0.5 * math.sin(t * 5))
        for _, entry in pairs(markers) do
            if entry.pulse then
                entry.adorn.Transparency = math.clamp(entry.base + a, 0, 1)
            end
        end
    end
    local mm = state.mm
    if mm and settings.minimap then
        local root = player.Character and player.Character:FindFirstChild("HumanoidRootPart")
        local board = workspace:FindFirstChild("Flag")
        local parts = board and board:FindFirstChild("Parts")
        if root and parts and mm.x0 then
            local grid = state.lastGrid
            if grid then
                local x = math.round((root.Position.X - grid.rawMinX) / grid.cellX)
                local z = math.round((root.Position.Z - grid.rawMinZ) / grid.cellZ)
                mm.player.Position = Vector2.new(mm.x0 + (x - mm.minX) * mm.scale + mm.scale / 2, mm.y0 + (z - mm.minZ) * mm.scale + mm.scale / 2)
                mm.player.Radius = math.max(2, mm.scale * 0.3)
                mm.player.Visible = true
            end
        else
            mm.player.Visible = false
        end
    end
end)

task.spawn(function()
    while state.alive and not window.unloaded do
        local ok, err = pcall(function()
            local board = workspace:FindFirstChild("Flag")
            local parts = board and board:FindFirstChild("Parts")
            if parts then
                local _, _, _, _, _, bounds = readBoard(parts)
                state.lastGrid = bounds
            end
            update()
        end)
        if not ok and state.alive then
            pcall(function() setText(status, "Error: " .. tostring(err)) end)
            task.wait(1)
        end
        task.wait(if settings.auto or settings.autoOpen then 0.05 else 0.4)
    end
    state.cleanup()
end)
return "bebebebe"
