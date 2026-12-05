--[[
    ╔═══════════════════════════════════════════════════════════════╗
    ║   SUPJEW HUB  —  RoChess Assistant (Rayfield Edition)         ║
    ║                                                               ║
    ║   • Local Luau search engine (negamax + TT + LMR + quiescence)║
    ║   • ORANGE board hints (customizable)                         ║
    ║   • Threat map / target map overlays                          ║
    ║   • Draggable live evaluation bar                             ║
    ║   • Opening book + instant predicted replies                  ║
    ║   • Puzzle / Rush solver                                      ║
    ║   • Opponent analysis + engine-pattern alerts                 ║
    ║   • Clock-aware timing, human-like delays, capture delay      ║
    ║   • Auto rematch (color modes), stats, eval timeline          ║
    ║   • Sounds, anti-AFK, fullbright, FPS boost, rejoin / hop     ║
    ║   • Keybinds: G play best · P auto play · X stop · K solve    ║
    ╚═══════════════════════════════════════════════════════════════╝
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local Lighting = game:GetService("Lighting")
local TeleportService = game:GetService("TeleportService")
local SoundService = game:GetService("SoundService")
local Debris = game:GetService("Debris")
local VirtualUser = game:GetService("VirtualUser")

local ChessClient = ReplicatedStorage:FindFirstChild("ChessClient")
local Chess = ReplicatedStorage:FindFirstChild("Chess")

if game.PlaceId == 130878180532794 and Chess and ChessClient then
    local Engine = require(Chess:WaitForChild("Engine"))
    local Bot = require(Chess:WaitForChild("Bot"))
    local App = require(ChessClient:WaitForChild("App"))

    --══════════════════════════ ENGINE ══════════════════════════
    local PIECE_VALUES = {100, 320, 335, 500, 950, 20000}
    local moveFrom, moveTo, movePromo, moveFlag = Engine.moveFrom, Engine.moveTo, Engine.movePromo, Engine.moveFlag
    local abs, max, min = math.abs, math.max, math.min
    local clock = os.clock

    local function search(position, options)
        local startTime = clock()
        local deadline = startTime + options.seconds
        local lastSlice = startTime
        local nodes = 0
        local stopped = false
        local tt, history, killers, killers2, moveCache = {}, {}, {}, {}, {}

        local function tick()
            nodes += 1
            if nodes % 32 ~= 0 then return not stopped end
            local now = clock()
            if now - lastSlice >= options.slice and now < deadline then
                task.wait()
                now = clock()
                lastSlice = now
            end
            stopped = (deadline <= now) or options.cancelled()
            return not stopped
        end

        local function isDraw()
            return position.halfmove >= 100 or position:repetitionCount() >= 3 or position:insufficientMaterial()
        end

        local function isQuiet(move)
            if position.board[moveTo(move)] == 0 and moveFlag(move) ~= Engine.F_EP then
                return movePromo(move) == 0
            end
            return false
        end

        local function orderMoves(moves, ttMove, ply)
            local scores = table.create(#moves)
            for i, move in ipairs(moves) do
                local victim = abs(position.board[moveTo(move)])
                if moveFlag(move) == Engine.F_EP then victim = Engine.PAWN end
                local promo = movePromo(move)
                if move == ttMove then
                    scores[i] = 1000000
                elseif victim == 0 and promo == 0 then
                    if move == killers[ply] then scores[i] = 10000
                    elseif move == killers2[ply] then scores[i] = 9000
                    else scores[i] = history[move * position.side] or 0 end
                else
                    local attacker = abs(position.board[moveFrom(move)])
                    scores[i] = 12000 + (PIECE_VALUES[victim] or 0) * 16 - (PIECE_VALUES[attacker] or 0) + (PIECE_VALUES[promo] or 0)
                end
            end
            return scores
        end

        local function pickBest(moves, scores, index)
            local origin = index
            for j = index + 1, #moves do
                if scores[j] > scores[index] then index = j end
            end
            moves[origin], moves[index] = moves[index], moves[origin]
            scores[origin], scores[index] = scores[index], scores[origin]
            return moves[origin]
        end

        local function quiescence(alpha, beta, ply, qdepth)
            if not tick() then return 0 end
            local inCheck = position:inCheck()
            local moves
            if inCheck then
                moves = position:legalMoves()
                if #moves == 0 then return -30000 + ply end
            else
                moves = moveCache[ply]
                if moves then table.clear(moves) else moves = {} moveCache[ply] = moves end
                local count = position:genPseudo(moves, false)
                local side = position.side
                local hasLegal = false
                for i = 1, count do
                    position:makeMove(moves[i])
                    hasLegal = not position:isAttacked(position.kingSq[side], -side)
                    position:undoMove()
                    if hasLegal then break end
                end
                if not hasLegal then return 0 end
            end
            if isDraw() then return 0 end
            if ply >= 80 then return Bot.evaluate(position) end
            if not inCheck then
                local standPat = Bot.evaluate(position)
                if beta <= standPat then return standPat end
                alpha = max(alpha, standPat)
                if qdepth <= 0 then return alpha end
                local n = 0
                for _, move in ipairs(moves) do
                    if not isQuiet(move) then
                        n += 1
                        moves[n] = move
                    end
                end
                for i = #moves, n + 1, -1 do moves[i] = nil end
            end
            local scores = orderMoves(moves, nil, ply)
            for i = 1, #moves do
                local move = pickBest(moves, scores, i)
                local side = position.side
                position:makeMove(move)
                local score
                if inCheck or not position:isAttacked(position.kingSq[side], -side) then
                    score = -quiescence(-beta, -alpha, ply + 1, qdepth - 1)
                end
                position:undoMove()
                if stopped then return 0 end
                if score then
                    if beta <= score then return score end
                    alpha = max(alpha, score)
                end
            end
            return alpha
        end

        local function negamax(depth, alpha, beta, ply)
            if depth <= 0 then return quiescence(alpha, beta, ply, 10) end
            if not tick() then return 0 end
            local h1, h2, halfmove = position.h1, position.h2, position.halfmove
            local key = bit32.band(h1, 65535)
            local entry = tt[key]
            local reps = position:repetitionCount()
            if entry and (entry.h1 ~= h1 or entry.h2 ~= h2 or entry.half ~= halfmove or reps > 1) then
                entry = nil
            end
            if entry and depth <= entry.depth then
                local score = entry.score
                if score > 29000 then score -= ply
                elseif score < -29000 then score += ply end
                if entry.bound == 0 or (entry.bound == 1 and beta <= score) or (entry.bound == -1 and score <= alpha) then
                    return score
                end
            end
            local inCheck = position:inCheck()
            local moves = position:legalMoves()
            if #moves == 0 then return inCheck and (-30000 + ply) or 0 end
            if halfmove >= 100 or reps >= 3 or position:insufficientMaterial() then return 0 end
            local ttMove = entry and entry.best or nil
            local scores = orderMoves(moves, ttMove, ply)
            local bestMove = moves[1]
            local bestScore = alpha
            local overallBest = -32000
            for i = 1, #moves do
                local move = pickBest(moves, scores, i)
                local quiet = isQuiet(move)
                position:makeMove(move)
                local score
                if i == 1 then
                    score = -negamax(depth - 1, -beta, -bestScore, ply + 1)
                else
                    local reduce = depth >= 3 and i >= 5 and quiet and not (inCheck or position:inCheck())
                    if reduce then
                        if move == killers[ply] then reduce = false
                        else reduce = (beta == bestScore + 1) end
                    end
                    if reduce then
                        score = -negamax(depth - 2, -bestScore - 1, -bestScore, ply + 1)
                    end
                    if not stopped and (score == nil or bestScore < score) then
                        score = -negamax(depth - 1, -bestScore - 1, -bestScore, ply + 1)
                        if not stopped and bestScore < score and score < beta then
                            score = -negamax(depth - 1, -beta, -bestScore, ply + 1)
                        end
                    end
                end
                position:undoMove()
                if stopped then return 0 end
                if overallBest < score then
                    bestMove = move
                    overallBest = score
                end
                bestScore = max(bestScore, score)
                if beta <= bestScore then
                    if quiet then
                        if killers[ply] ~= move then
                            killers2[ply] = killers[ply]
                            killers[ply] = move
                        end
                        local hkey = move * position.side
                        history[hkey] = min(8000, (history[hkey] or 0) + depth * depth)
                    end
                    break
                end
            end
            if reps < 2 and (not entry or entry.depth <= depth) then
                local storeScore = overallBest
                if overallBest > 29000 then storeScore = overallBest + ply
                elseif overallBest < -29000 then storeScore = overallBest - ply end
                local record = tt[key] or {}
                record.h1, record.h2, record.half = h1, h2, halfmove
                record.depth, record.best, record.score = depth, bestMove, storeScore
                record.bound = overallBest <= alpha and -1 or (beta <= overallBest and 1 or 0)
                tt[key] = record
            end
            return overallBest
        end

        local function extractLine(move, maxLen)
            local line = {}
            for _ = 1, maxLen do
                if not (move and table.find(position:legalMoves(), move)) then break end
                line[#line + 1] = position:moveToUci(move)
                position:makeMove(move)
                local entry = tt[bit32.band(position.h1, 65535)]
                if entry then
                    if entry.h1 == position.h1 and entry.h2 == position.h2 and entry.half == position.halfmove then
                        move = entry.best
                    else
                        move = false
                    end
                else
                    move = nil
                end
            end
            for _ = 1, #line do position:undoMove() end
            return line
        end

        local rootMoves = position:legalMoves()
        if #rootMoves == 0 then
            return {terminal = position:inCheck() and "Checkmate" or "Stalemate", nodes = 0, depth = 0, elapsed = 0, lines = {}}
        end
        if isDraw() then
            return {terminal = "Draw", nodes = 0, depth = 0, elapsed = 0, lines = {}}
        end
        local side = position.side
        local lineCount = min(options.lines, #rootMoves)
        local bestMove = rootMoves[1]
        local bestStatic = -32000
        for _, move in ipairs(rootMoves) do
            position:makeMove(move)
            local score = -Bot.evaluate(position)
            position:undoMove()
            if bestStatic < score then bestMove, bestStatic = move, score end
        end
        local result = {best = position:moveToUci(bestMove), score = bestStatic * side, depth = 0, nodes = 0, elapsed = 0, lines = {}}
        for depth = 1, options.depth do
            if deadline <= clock() or options.cancelled() then break end
            local scores = orderMoves(rootMoves, bestMove, 0)
            local ranked = {}
            for i = 1, #rootMoves do
                local move = pickBest(rootMoves, scores, i)
                local threshold = ranked[lineCount] and ranked[lineCount].score or -32000
                position:makeMove(move)
                local score = -negamax(depth - 1, -32000, -threshold, 1)
                position:undoMove()
                if stopped then break end
                if #ranked < lineCount or threshold < score then
                    ranked[#ranked + 1] = {move = move, score = score}
                    table.sort(ranked, function(a, b) return a.score > b.score end)
                    if lineCount < #ranked then table.remove(ranked) end
                end
            end
            if stopped then break end
            local lines = {}
            for _, entry in ipairs(ranked) do
                lines[#lines + 1] = {moves = extractLine(entry.move, min(depth, 12)), score = entry.score * side}
            end
            bestMove = ranked[1].move
            result = {
                best = position:moveToUci(bestMove),
                score = ranked[1].score * side,
                depth = depth,
                nodes = nodes,
                elapsed = clock() - startTime,
                lines = lines,
            }
            if options.progress then options.progress(result) end
            if abs(ranked[1].score) > 29000 then break end
        end
        if options.cancelled() then return nil end
        result.nodes = nodes
        result.elapsed = clock() - startTime
        return result
    end

    local function buildPosition(fen, ucis)
        local pos = Engine.new(fen)
        for i, uci in ipairs(ucis or {}) do
            local move = pos:moveFromUci(uci)
            assert(move and move ~= 0, "Invalid recorded move at ply " .. i)
            pos:makeMove(move)
        end
        return pos
    end

    local function analyse(fen, ucis, opts)
        opts = opts or {}
        local strength = math.clamp(opts.strength or 100, 25, 100)
        local position = opts.position or buildPosition(fen, ucis)
        local config = {
            seconds = math.clamp(opts.seconds or 3, 0.05, 45),
            depth = math.clamp(math.floor(opts.depth or 18), 1, 32),
            lines = math.clamp(math.floor(opts.lines or 1), strength < 100 and 3 or 1, 3),
            slice = math.clamp(opts.slice or 0.007, 0.002, 0.014),
            cancelled = opts.cancelled or function() return false end,
            progress = opts.progress,
        }
        local result = search(position, config)
        if result and strength < 100 and abs(result.score or 0) < 29000 then
            local window = (100 - strength) * 3
            local pool = {}
            for _, line in ipairs(result.lines) do
                if abs(line.score - result.score) <= window then pool[#pool + 1] = line end
            end
            if #pool > 1 and math.random() < (100 - strength) / 75 then
                result.best = pool[math.random(#pool)].moves[1]
            end
        end
        return result
    end

    if ... == "engine-only" then
        return analyse
    end

    --══════════════════════════ HUB STATE ══════════════════════════
    local env = (type(getgenv) == "function" and getgenv()) or _G

    if type(env.SupjewHubRoChess) == "table" and type(env.SupjewHubRoChess.Unload) == "function" then
        pcall(env.SupjewHubRoChess.Unload)
    end
    if type(env.NoicRoChessStandalone) == "table" and type(env.NoicRoChessStandalone.Unload) == "function" then
        pcall(env.NoicRoChessStandalone.Unload)
    end

    local S = {
        Preset = "Max", Depth = 32, ThinkTime = 12, Strength = 100, Lines = 1, Slice = 0.007,
        AutoPlay = false, Hints = true,
        HintColor = Color3.fromRGB(255, 140, 0), -- ORANGE
        OpponentColor = Color3.fromRGB(96, 176, 255),
        ArrowWidth = 0.15, TintAlpha = 0.34,
        ThreatMap = false, TargetMap = false,
        EvalBar = true, EvalBarHeight = 260,
        MinDelay = 0, MaxDelay = 0, CaptureDelay = 0,
        ClockAware = true, TimeFraction = 18,
        InstantReply = true, OpeningBook = true, BookPlies = 8,
        AutoRematch = false, SearchDelay = 3, RematchColor = "Same", BotName = "",
        OpponentAnalysis = false, EngineAlerts = false, AlertMinMoves = 10, AlertMatchRate = 90,
        PuzzleAutoSolve = false,
        Sounds = true, Volume = 0.5, AntiAfk = true, Fullbright = false, FpsBoost = false,
        LowTimeAlert = true, DangerAlerts = true, MateAlerts = true,
    }

    local Hub = {
        Running = true,
        Settings = S,
        Connections = {},
        Generation = 0,
        Analyse = analyse,
        Manual = false,
        Busy = false,
        Version = "2.0",
    }
    env.SupjewHubRoChess = Hub

    local PRESETS = {
        Bullet = {Depth = 12, ThinkTime = 0.35, Strength = 100, Lines = 1, MinDelay = 0, MaxDelay = 0.15},
        Quick = {Depth = 10, ThinkTime = 0.6, Strength = 100, Lines = 1, MinDelay = 0, MaxDelay = 0},
        Balanced = {Depth = 20, ThinkTime = 3, Strength = 85, Lines = 1, MinDelay = 0.3, MaxDelay = 1},
        Max = {Depth = 32, ThinkTime = 12, Strength = 100, Lines = 1, MinDelay = 0, MaxDelay = 0},
    }

    local BOOK = {
        [""] = {"e2e4", "d2d4", "g1f3", "c2c4"},
        ["e2e4"] = {"e7e5", "c7c5", "e7e6", "c7c6"},
        ["d2d4"] = {"d7d5", "g8f6"},
        ["g1f3"] = {"d7d5", "g8f6", "c7c5"},
        ["c2c4"] = {"e7e5", "g8f6", "c7c5"},
        ["e2e4 e7e5"] = {"g1f3", "f1c4", "b1c3"},
        ["e2e4 c7c5"] = {"g1f3", "b1c3", "c2c3"},
        ["e2e4 e7e6"] = {"d2d4"},
        ["e2e4 c7c6"] = {"d2d4"},
        ["e2e4 d7d5"] = {"e4d5"},
        ["e2e4 g8f6"] = {"e4e5"},
        ["d2d4 d7d5"] = {"c2c4", "g1f3"},
        ["d2d4 g8f6"] = {"c2c4", "g1f3"},
        ["e2e4 e7e5 g1f3"] = {"b8c6", "g8f6"},
        ["e2e4 e7e5 g1f3 b8c6"] = {"f1b5", "f1c4", "d2d4"},
        ["e2e4 e7e5 g1f3 b8c6 f1b5"] = {"a7a6", "g8f6"},
        ["e2e4 e7e5 g1f3 b8c6 f1b5 a7a6"] = {"b5a4"},
        ["e2e4 e7e5 g1f3 b8c6 f1b5 a7a6 b5a4"] = {"g8f6", "b7b5"},
        ["e2e4 e7e5 g1f3 b8c6 f1c4"] = {"f8c5", "g8f6"},
        ["e2e4 e7e5 f1c4"] = {"g8f6", "f8c5"},
        ["e2e4 c7c5 g1f3"] = {"d7d6", "b8c6", "e7e6"},
        ["e2e4 c7c5 g1f3 d7d6"] = {"d2d4"},
        ["e2e4 c7c5 g1f3 d7d6 d2d4"] = {"c5d4"},
        ["e2e4 c7c5 g1f3 d7d6 d2d4 c5d4"] = {"f3d4"},
        ["e2e4 c7c5 g1f3 d7d6 d2d4 c5d4 f3d4"] = {"g8f6"},
        ["e2e4 c7c5 g1f3 d7d6 d2d4 c5d4 f3d4 g8f6"] = {"b1c3"},
        ["d2d4 d7d5 c2c4"] = {"e7e6", "c7c6", "d5c4"},
        ["d2d4 d7d5 c2c4 e7e6"] = {"b1c3", "g1f3"},
        ["d2d4 d7d5 c2c4 c7c6"] = {"g1f3", "b1c3"},
        ["d2d4 d7d5 g1f3"] = {"g8f6", "e7e6"},
        ["d2d4 g8f6 c2c4"] = {"e7e6", "g7g6"},
        ["d2d4 g8f6 c2c4 g7g6"] = {"b1c3"},
        ["d2d4 g8f6 c2c4 g7g6 b1c3"] = {"f8g7", "d7d5"},
        ["g1f3 d7d5"] = {"d2d4", "g2g3", "c2c4"},
        ["c2c4 e7e5"] = {"b1c3", "g2g3"},
        ["c2c4 g8f6"] = {"b1c3", "g1f3"},
    }

    local SQUARES = {}
    for rank = 1, 8 do
        for file = 1, 8 do
            local alg = string.char(96 + file) .. tostring(rank)
            local ok, idx = pcall(Engine.algToIndex64, alg)
            if ok and idx ~= nil then SQUARES[#SQUARES + 1] = {alg = alg, idx = idx} end
        end
    end

    local PROMO = {q = 5, r = 4, b = 3, n = 2}
    local THREAT_COLOR = Color3.fromRGB(255, 64, 64)
    local TARGET_COLOR = Color3.fromRGB(255, 196, 64)

    local Rayfield, Window
    local Elements = {}
    local StatusLabel, SearchInfoLabel, OpponentLabel, OpponentLineLabel, AlertLabel
    local PuzzleStatusLabel, PuzzleMoveLabel, TimelineLabel, StatsParagraph
    local LineLabels = {}
    local applyingPreset, loadingConfig = false, false

    --══════════════════════════ SMALL HELPERS ══════════════════════════
    local function notify(title, content, duration)
        if Rayfield then
            pcall(function()
                Rayfield:Notify({Title = title, Content = content, Duration = duration or 5, Image = 4483362458})
            end)
        end
    end

    local function formatScore(score)
        if abs(score) <= 29000 then
            return string.format("%+.2f", score / 100)
        end
        local owner = score > 0 and "White" or "Black"
        return owner .. " mate " .. math.ceil((30000 - abs(score)) / 2)
    end

    local function formatScoreShort(score)
        if abs(score) <= 29000 then
            return string.format("%+.2f", score / 100)
        end
        return (score > 0 and "+M" or "-M") .. math.ceil((30000 - abs(score)) / 2)
    end

    local function playSound(kind)
        if not S.Sounds then return end
        pcall(function()
            local sound = Instance.new("Sound")
            sound.SoundId = kind == "alert" and "rbxasset://sounds/electronicpingshort.wav" or "rbxasset://sounds/clickfast.wav"
            sound.Volume = math.clamp(S.Volume, 0, 1) * (kind == "move" and 0.6 or 1)
            sound.Parent = SoundService
            sound:Play()
            Debris:AddItem(sound, 3)
        end)
    end

    local function copyText(text)
        if type(setclipboard) == "function" and pcall(setclipboard, text) then
            Hub.Status = "Copied"
            if StatusLabel then pcall(function() StatusLabel:Set("Copied") end) end
        else
            notify("Clipboard", "Clipboard unavailable in this executor.")
        end
    end

    --══════════════════════════ BOARD MARKS ══════════════════════════
    local function clearOpponentMark()
        local board = Hub.OpponentMarkedBoard
        Hub.OpponentMarkedBoard = nil
        Hub.OpponentMarkedMove = nil
        if board then pcall(function() board:setArrow("supjew-opponent", nil) end) end
    end

    local function clearMarks(keepOpponent)
        if Hub.MarkedBoard then
            local board = Hub.MarkedBoard
            Hub.MarkedBoard = nil
            Hub.MarkedMove = nil
            pcall(function()
                board:setArrow("supjew-hint", nil)
                board:setTint("supjew-hint", nil)
            end)
        end
        if not keepOpponent then clearOpponentMark() end
    end

    local function markHint(uci)
        local board = App.board
        if not (board and uci) then return end
        if Hub.MarkedBoard and Hub.MarkedBoard ~= board then clearMarks() end
        if Hub.MarkedBoard == board and Hub.MarkedMove == uci and board.arrows and board.arrows["supjew-hint"] then
            return
        end
        local from = Engine.algToIndex64(uci:sub(1, 2))
        local to = Engine.algToIndex64(uci:sub(3, 4))
        if from ~= nil and to ~= nil then
            if pcall(function()
                board:setTint("supjew-hint", from, S.HintColor, S.TintAlpha)
                board:setArrow("supjew-hint", from, to, S.HintColor, S.ArrowWidth)
            end) then
                Hub.MarkedBoard = board
                Hub.MarkedMove = uci
            end
        end
    end

    local function markOpponent(uci)
        if not (S.OpponentAnalysis and uci and App.board) then return end
        local board = App.board
        if Hub.OpponentMarkedBoard ~= board then clearOpponentMark() end
        if Hub.OpponentMarkedMove == uci and board.arrows and board.arrows["supjew-opponent"] then
            return
        end
        local from = Engine.algToIndex64(uci:sub(1, 2))
        local to = Engine.algToIndex64(uci:sub(3, 4))
        if from ~= nil and to ~= nil then
            if pcall(function()
                board:setArrow("supjew-opponent", from, to, S.OpponentColor, max(0.06, S.ArrowWidth * 0.66))
            end) then
                Hub.OpponentMarkedBoard = board
                Hub.OpponentMarkedMove = uci
            end
        end
    end

    --══════════════════════════ THREAT / TARGET MAP ══════════════════════════
    local threatIds, threatKey, threatsSupported = {}, nil, true

    local function clearThreats()
        if App.board then
            for _, id in ipairs(threatIds) do
                pcall(function() App.board:setTint(id, nil) end)
            end
        end
        table.clear(threatIds)
        threatKey = nil
    end

    local function paintThreats(session)
        if not threatsSupported then return end
        if not (S.ThreatMap or S.TargetMap) then
            if #threatIds > 0 then clearThreats() end
            return
        end
        if not (session and session.engine and App.board) or session.over or session.viewPly ~= #session.ucis then
            if #threatIds > 0 then clearThreats() end
            return
        end
        local engine = session.engine
        local key = engine:getFen() .. "|" .. tostring(S.ThreatMap) .. tostring(S.TargetMap) .. tostring(session.myColor)
        if key == threatKey then return end
        clearThreats()
        local ok = pcall(function()
            for _, sq in ipairs(SQUARES) do
                local piece = engine.board[sq.idx]
                if type(piece) == "number" and piece ~= 0 then
                    local mine = piece * session.myColor > 0
                    if mine and S.ThreatMap and engine:isAttacked(sq.idx, -session.myColor) then
                        local id = "supjew-threat-" .. sq.alg
                        App.board:setTint(id, sq.idx, THREAT_COLOR, 0.32)
                        threatIds[#threatIds + 1] = id
                    elseif not mine and S.TargetMap and engine:isAttacked(sq.idx, session.myColor) then
                        local id = "supjew-target-" .. sq.alg
                        App.board:setTint(id, sq.idx, TARGET_COLOR, 0.26)
                        threatIds[#threatIds + 1] = id
                    end
                end
            end
        end)
        if not ok then
            threatsSupported = false
            clearThreats()
            notify("Threat map", "Attack overlay is unsupported in this game version.")
        else
            threatKey = key
        end
    end

    --══════════════════════════ EVAL BAR WIDGET ══════════════════════════
    local evalGui, evalFrame, evalFill, evalScoreLabel, evalDepthLabel, evalTween, lastBarFraction
    local evalDragging, evalDragStart, evalDragPos = false, nil, nil

    local function destroyEvalBar()
        if evalTween then pcall(function() evalTween:Cancel() end) end
        if evalGui then pcall(function() evalGui:Destroy() end) end
        evalGui, evalFrame, evalFill, evalScoreLabel, evalDepthLabel, evalTween = nil, nil, nil, nil, nil, nil
        lastBarFraction = nil
        evalDragging = false
    end

    local function createEvalBar()
        destroyEvalBar()
        local ok = pcall(function()
            local gui = Instance.new("ScreenGui")
            gui.Name = "SupjewEvalBar"
            gui.ResetOnSpawn = false
            gui.DisplayOrder = 999
            gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
            local parent = Players.LocalPlayer:WaitForChild("PlayerGui")
            if type(gethui) == "function" then
                local okh, hidden = pcall(gethui)
                if okh and hidden then parent = hidden end
            end
            gui.Parent = parent

            local frame = Instance.new("Frame")
            frame.Name = "Bar"
            frame.AnchorPoint = Vector2.new(0, 0.5)
            frame.Position = UDim2.new(0, 14, 0.5, 0)
            frame.Size = UDim2.new(0, 46, 0, S.EvalBarHeight)
            frame.BackgroundColor3 = Color3.fromRGB(26, 20, 14)
            frame.BackgroundTransparency = 0.12
            frame.BorderSizePixel = 0
            frame.Active = true
            frame.Parent = gui
            local corner = Instance.new("UICorner")
            corner.CornerRadius = UDim.new(0, 8)
            corner.Parent = frame
            local stroke = Instance.new("UIStroke")
            stroke.Color = Color3.fromRGB(255, 140, 0)
            stroke.Transparency = 0.35
            stroke.Thickness = 1.5
            stroke.Parent = frame

            local scoreLabel = Instance.new("TextLabel")
            scoreLabel.Size = UDim2.new(1, 0, 0, 20)
            scoreLabel.Position = UDim2.new(0, 0, 0, 2)
            scoreLabel.BackgroundTransparency = 1
            scoreLabel.Text = "0.00"
            scoreLabel.TextColor3 = Color3.fromRGB(255, 190, 120)
            scoreLabel.Font = Enum.Font.GothamBold
            scoreLabel.TextSize = 11
            scoreLabel.Parent = frame

            local track = Instance.new("Frame")
            track.Position = UDim2.new(0.5, -9, 0, 24)
            track.Size = UDim2.new(0, 18, 1, -48)
            track.BackgroundColor3 = Color3.fromRGB(14, 12, 10)
            track.BorderSizePixel = 0
            track.Parent = frame
            local trackCorner = Instance.new("UICorner")
            trackCorner.CornerRadius = UDim.new(0, 5)
            trackCorner.Parent = track

            local fill = Instance.new("Frame")
            fill.AnchorPoint = Vector2.new(0, 1)
            fill.Position = UDim2.new(0, 0, 1, 0)
            fill.Size = UDim2.new(1, 0, 0.5, 0)
            fill.BackgroundColor3 = Color3.fromRGB(245, 240, 232)
            fill.BorderSizePixel = 0
            fill.Parent = track
            local fillCorner = Instance.new("UICorner")
            fillCorner.CornerRadius = UDim.new(0, 5)
            fillCorner.Parent = fill

            local depthLabel = Instance.new("TextLabel")
            depthLabel.Size = UDim2.new(1, 0, 0, 18)
            depthLabel.Position = UDim2.new(0, 0, 1, -20)
            depthLabel.BackgroundTransparency = 1
            depthLabel.Text = "d0"
            depthLabel.TextColor3 = Color3.fromRGB(200, 160, 110)
            depthLabel.Font = Enum.Font.GothamMedium
            depthLabel.TextSize = 10
            depthLabel.Parent = frame

            frame.InputBegan:Connect(function(input)
                if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                    evalDragging = true
                    evalDragStart = input.Position
                    evalDragPos = frame.Position
                    input.Changed:Connect(function()
                        if input.UserInputState == Enum.UserInputState.End then evalDragging = false end
                    end)
                end
            end)

            evalGui, evalFrame, evalFill, evalScoreLabel, evalDepthLabel = gui, frame, fill, scoreLabel, depthLabel
        end)
        if not ok then destroyEvalBar() end
    end

    local function updateEvalBar(result)
        if not (evalGui and result) then return end
        local score = result.score or 0
        local fraction
        if abs(score) > 29000 then
            fraction = score > 0 and 0.97 or 0.03
        else
            fraction = 0.5 + math.clamp(score / 1600, -0.46, 0.46)
        end
        pcall(function()
            evalScoreLabel.Text = formatScoreShort(score)
            evalDepthLabel.Text = "d" .. (result.depth or 0)
        end)
        if lastBarFraction ~= fraction then
            lastBarFraction = fraction
            if evalTween then pcall(function() evalTween:Cancel() end) end
            local ok, tween = pcall(function()
                return TweenService:Create(evalFill, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {Size = UDim2.new(1, 0, fraction, 0)})
            end)
            if ok then evalTween = tween tween:Play() end
        end
    end

    --══════════════════════════ LIGHTING EXTRAS ══════════════════════════
    local lightingBackup, fpsBackup, disabledEffects

    local function applyFullbright(on)
        pcall(function()
            if on then
                lightingBackup = lightingBackup or {
                    Brightness = Lighting.Brightness, ClockTime = Lighting.ClockTime,
                    OutdoorAmbient = Lighting.OutdoorAmbient, Ambient = Lighting.Ambient,
                    GlobalShadows = Lighting.GlobalShadows, FogEnd = Lighting.FogEnd,
                }
                Lighting.Brightness = 2
                Lighting.ClockTime = 14
                Lighting.OutdoorAmbient = Color3.fromRGB(200, 200, 200)
                Lighting.Ambient = Color3.fromRGB(160, 160, 160)
                Lighting.GlobalShadows = false
                Lighting.FogEnd = 1e9
            elseif lightingBackup then
                for k, v in pairs(lightingBackup) do Lighting[k] = v end
                lightingBackup = nil
            end
        end)
    end

    local function applyFpsBoost(on)
        pcall(function()
            if on then
                fpsBackup = fpsBackup or {GlobalShadows = Lighting.GlobalShadows, FogEnd = Lighting.FogEnd}
                Lighting.GlobalShadows = false
                Lighting.FogEnd = 1e9
                disabledEffects = disabledEffects or {}
                for _, fx in ipairs(Lighting:GetChildren()) do
                    if fx:IsA("PostEffect") and fx.Enabled then
                        fx.Enabled = false
                        disabledEffects[#disabledEffects + 1] = fx
                    end
                end
                local terrain = workspace:FindFirstChildOfClass("Terrain")
                if terrain then
                    fpsBackup.WaterWaveSize = terrain.WaterWaveSize
                    fpsBackup.WaterWaveSpeed = terrain.WaterWaveSpeed
                    fpsBackup.WaterReflectance = terrain.WaterReflectance
                    terrain.WaterWaveSize = 0
                    terrain.WaterWaveSpeed = 0
                    terrain.WaterReflectance = 0
                end
            elseif fpsBackup then
                for k, v in pairs(fpsBackup) do
                    if k == "WaterWaveSize" or k == "WaterWaveSpeed" or k == "WaterReflectance" then
                        local terrain = workspace:FindFirstChildOfClass("Terrain")
                        if terrain then terrain[k] = v end
                    else
                        Lighting[k] = v
                    end
                end
                if disabledEffects then
                    for _, fx in ipairs(disabledEffects) do
                        if fx.Parent then fx.Enabled = true end
                    end
                end
                fpsBackup, disabledEffects = nil, nil
            end
        end)
    end

    --══════════════════════════ STATE / SETTINGS ══════════════════════════
    local function setStatus(text)
        if Hub.Status ~= text then
            Hub.Status = text
            if StatusLabel then pcall(function() StatusLabel:Set(text) end) end
        end
    end

    local function setPuzzleStatus(text)
        if PuzzleStatusLabel then pcall(function() PuzzleStatusLabel:Set(text) end) end
    end

    local function resetAnalysis()
        Hub.Generation += 1
        Hub.Result, Hub.ResultFen, Hub.AttemptedFen = nil, nil, nil
        Hub.OpponentResult, Hub.OpponentFen, Hub.OpponentAttemptedFen = nil, nil, nil
        Hub.OpponentSample, Hub.LastReviewedReply = nil, nil
        Hub.PuzzleAttemptedFen = nil
        Hub.Prediction = nil
        if OpponentLabel then pcall(function() OpponentLabel:Set(S.OpponentAnalysis and "Waiting for opponent" or "Off") end) end
        if OpponentLineLabel then pcall(function() OpponentLineLabel:Set("") end) end
        clearMarks()
        clearThreats()
    end

    local VISUAL_KEYS = {
        HintColor = true, OpponentColor = true, ArrowWidth = true, TintAlpha = true,
        ThreatMap = true, TargetMap = true, EvalBar = true, EvalBarHeight = true,
        Sounds = true, Volume = true, AntiAfk = true, Fullbright = true, FpsBoost = true,
        LowTimeAlert = true, DangerAlerts = true, MateAlerts = true,
    }

    local function setSetting(key, value, custom)
        if applyingPreset then return end
        if (key == "HintColor" or key == "OpponentColor") and typeof(value) ~= "Color3" then return end
        if S[key] == value then return end
        S[key] = value

        if key == "MinDelay" and S.MaxDelay < value then
            S.MaxDelay = value
            if Elements.MaxDelay then pcall(Elements.MaxDelay.Set, Elements.MaxDelay, value) end
        elseif key == "MaxDelay" and value < S.MinDelay then
            S.MinDelay = value
            if Elements.MinDelay then pcall(Elements.MinDelay.Set, Elements.MinDelay, value) end
        end
        if key == "PuzzleAutoSolve" and not value then Hub.PuzzleRequest = nil end
        if custom and not loadingConfig and S.Preset ~= "Custom" then
            S.Preset = "Custom"
            if Elements.Preset then pcall(Elements.Preset.Set, Elements.Preset, "Custom") end
        end

        if key == "EvalBar" then
            if value then createEvalBar() else destroyEvalBar() end
        elseif key == "EvalBarHeight" then
            if evalFrame then evalFrame.Size = UDim2.new(0, 46, 0, value) end
        elseif key == "Fullbright" then
            applyFullbright(value)
        elseif key == "FpsBoost" then
            applyFpsBoost(value)
        elseif key == "ThreatMap" or key == "TargetMap" then
            clearThreats()
        elseif key == "HintColor" or key == "ArrowWidth" or key == "TintAlpha" then
            clearMarks()
        elseif key == "OpponentColor" then
            clearOpponentMark()
        end

        if not VISUAL_KEYS[key] then
            Hub.Manual = false
            resetAnalysis()
        end
    end

    local function applyPreset(name)
        local preset = PRESETS[name]
        if not preset then
            S.Preset = name
            return
        end
        applyingPreset = true
        S.Preset = name
        for k, v in pairs(preset) do
            S[k] = v
            if Elements[k] then pcall(Elements[k].Set, Elements[k], v) end
        end
        applyingPreset = false
        Hub.Manual = false
        resetAnalysis()
    end

    --══════════════════════════ GAME HELPERS ══════════════════════════
    local function isPlayableGame(session)
        if not (session and (session.kind == "bot" or session.kind == "online")) then return false end
        if not (session.myColor == Engine.WHITE or session.myColor == Engine.BLACK) then return false end
        if not session.engine or type(session.ucis) ~= "table" then return false end
        return session.viewPly == #session.ucis
    end

    local function isMyTurnSafe(session)
        return isPlayableGame(session) and not session.over and session:isMyTurn()
    end

    local function isPuzzleSession(session)
        if not (session and (session.kind == "puzzle" or session.kind == "rush") and session.engine) then return false end
        if type(session.ucis) ~= "table" or type(session.pz) ~= "table" then return false end
        return session.viewPly == #session.ucis
    end

    local function getTimeLeft(session)
        local clocks = session.clocks
        local ms = clocks and clocks[session.myColor]
        if type(ms) ~= "number" then return math.huge end
        if type(session.turnStart) == "number" then
            ms -= (workspace:GetServerTimeNow() - session.turnStart) * 1000
        end
        return max(0, ms / 1000)
    end

    local function rebuildPosition(session, fen)
        local ok, pos = pcall(buildPosition, session.startFen or Engine.START_FEN, table.clone(session.ucis))
        if ok and pos:getFen() == fen then return pos end
        return Engine.new(fen)
    end

    local function playMove(session, fen, uci)
        if not (isMyTurnSafe(session) and App.session == session and session.engine:getFen() == fen) then return end
        if session.engine:moveFromUci(uci) then
            Hub.AttemptedFen = fen
            local ok = App.onBoardMove(Engine.algToIndex64(uci:sub(1, 2)), Engine.algToIndex64(uci:sub(3, 4)), PROMO[uci:sub(5)] or 0, false)
            setStatus(ok == true and ("Played " .. uci) or "Move rejected")
        else
            setStatus("Move invalidated")
        end
    end

    local lastRematchColor
    local function startRematch(session)
        if App.session ~= session or not session.over or App.searching or App.joining then return end
        if session.kind == "online" then
            App.newGame()
        else
            local mode = S.RematchColor
            local color
            if mode == "White" then color = "white"
            elseif mode == "Black" then color = "black"
            elseif mode == "Random" then color = math.random() < 0.5 and "white" or "black"
            elseif mode == "Alternate" then
                local prev = lastRematchColor or (session.myColor == Engine.BLACK and "black" or "white")
                color = prev == "white" and "black" or "white"
            else
                color = session.myColor == Engine.BLACK and "black" or "white"
            end
            lastRematchColor = color
            local bot = (S.BotName ~= "" and S.BotName) or session.bot or App.selectedBot or "jasper"
            App.startBotGame(bot, color)
        end
    end

    --══════════════════════════ STATS / DISPLAY ══════════════════════════
    local Stats = {Wins = 0, Losses = 0, Draws = 0, Games = 0, Puzzles = 0, BestDepth = 0}
    pcall(function()
        if type(readfile) == "function" then
            local saved = HttpService:JSONDecode(readfile("SupjewHub_RoChess_stats.json"))
            if type(saved) == "table" then
                for k in pairs(Stats) do
                    if type(saved[k]) == "number" then Stats[k] = saved[k] end
                end
            end
        end
    end)

    local function saveStats()
        pcall(function()
            if type(writefile) == "function" then
                writefile("SupjewHub_RoChess_stats.json", HttpService:JSONEncode(Stats))
            end
        end)
    end

    local function refreshStatsLabels()
        if StatsParagraph then
            pcall(function()
                StatsParagraph:Set({
                    Title = "Your record",
                    Content = string.format(
                        "Games %d  •  W %d / L %d / D %d\nPuzzles solved %d  •  Best depth %d",
                        Stats.Games, Stats.Wins, Stats.Losses, Stats.Draws, Stats.Puzzles, Stats.BestDepth
                    ),
                })
            end)
        end
    end

    local function updateResultLabels(result)
        Hub.Result = result
        if result.depth and result.depth > Stats.BestDepth then Stats.BestDepth = result.depth end
        if SearchInfoLabel then
            if result.book then
                pcall(function() SearchInfoLabel:Set("Opening book  |  instant move") end)
            else
                local nps = math.floor((result.nodes or 0) / max(result.elapsed or 0, 0.001))
                pcall(function()
                    SearchInfoLabel:Set(string.format("Depth %d  |  %d nodes  |  %d n/s", result.depth or 0, result.nodes or 0, nps))
                end)
            end
        end
        for i, label in ipairs(LineLabels) do
            local line = result.lines and result.lines[i]
            pcall(function()
                label:Set(not line and "" or (formatScore(line.score) .. "   " .. table.concat(line.moves, " ", 1, min(5, #line.moves))))
            end)
        end
        updateEvalBar(result)
    end

    local timeline = {}
    local BLOCKS = {"▁", "▂", "▃", "▄", "▅", "▆", "▇", "█"}
    local function pushTimeline(score)
        timeline[#timeline + 1] = math.clamp(score, -1000, 1000)
        if #timeline > 28 then table.remove(timeline, 1) end
        if TimelineLabel then
            local chars = {}
            for i, s in ipairs(timeline) do
                chars[i] = BLOCKS[math.clamp(math.floor((s + 1000) / 2000 * 8) + 1, 1, 8)]
            end
            pcall(function() TimelineLabel:Set(table.concat(chars)) end)
        end
    end

    --══════════════════════════ OPPONENT ANALYSIS ══════════════════════════
    local function showOpponentResult(result, fen, ply)
        if not result.best then return end
        Hub.OpponentResult = {Search = result, Fen = fen, Ply = ply}
        if OpponentLabel then
            pcall(function() OpponentLabel:Set(string.format("Best reply %s   |   Depth %d", result.best, result.depth)) end)
        end
        local moves = (result.lines[1] and result.lines[1].moves) or {result.best}
        if OpponentLineLabel then
            pcall(function() OpponentLineLabel:Set(formatScore(result.score) .. "   " .. table.concat(moves, " ", 1, min(5, #moves))) end)
        end
        markOpponent(result.best)
    end

    local function expectedReply(result, ply)
        if not S.OpponentAnalysis then return end
        for _, line in ipairs(result.lines) do
            if line.moves[1] == result.best and line.moves[2] then
                if OpponentLabel then
                    pcall(function() OpponentLabel:Set("After " .. result.best .. ", expect " .. line.moves[2]) end)
                end
                if OpponentLineLabel then
                    pcall(function() OpponentLineLabel:Set(formatScore(line.score) .. "   " .. table.concat(line.moves, " ", 2, min(5, #line.moves))) end)
                end
                Hub.OpponentResult = {Ply = ply + 1, Expected = line.moves[2], After = result.best}
                return
            end
        end
    end

    local function engineAlertCheck(session, ply)
        if not S.EngineAlerts then return end
        local sample = Hub.OpponentSample
        if not sample or sample.Session ~= session or sample.Ply ~= ply - 1
            or sample.Fullmove <= 6 or sample.LegalCount <= 1 or sample.Search.depth < 4 then
            return
        end
        local stats = Hub.OpponentStats
        if not stats or stats.Session ~= session then
            stats = {Session = session, Samples = {}, Seen = {}, Notified = false}
            Hub.OpponentStats = stats
        end
        if stats.Seen[ply] then return end
        stats.Seen[ply] = true
        local played = session.ucis[ply]
        local search = sample.Search
        local matched = played == search.best
        if not matched then
            for _, line in ipairs(search.lines) do
                if line.moves[1] == played then
                    matched = max(0, (search.score - line.score) * sample.Side) <= 30
                    break
                end
            end
        end
        stats.Samples[#stats.Samples + 1] = matched
        if #stats.Samples > max(12, S.AlertMinMoves) then table.remove(stats.Samples, 1) end
        local hits = 0
        for _, m in ipairs(stats.Samples) do if m then hits += 1 end end
        stats.Matches = hits
        stats.Rate = hits / #stats.Samples * 100
        if AlertLabel then
            pcall(function()
                AlertLabel:Set(string.format("Engine matches %d/%d (%d%%)", hits, #stats.Samples, math.floor(stats.Rate + 0.5)))
            end)
        end
        if not stats.Notified and #stats.Samples >= S.AlertMinMoves and stats.Rate >= S.AlertMatchRate then
            local info = session[session.myColor == Engine.WHITE and "black" or "white"]
            local name = type(info) ~= "table" and "Opponent" or (info.display or info.name or "Opponent")
            notify("Engine-like play", string.format(
                "%s matched %d/%d analysed moves within 0.30 pawns. This pattern alone cannot establish cheating.",
                name, hits, #stats.Samples), 8)
            playSound("alert")
            stats.Notified = true
        end
    end

    local function reviewOpponentReply(session)
        local opp = Hub.OpponentResult
        local ply = #session.ucis
        engineAlertCheck(session, ply)
        if ply < 1 or Hub.LastReviewedReply == ply then return end
        Hub.LastReviewedReply = ply
        if opp and opp.Ply == ply - 1 and (not opp.After or session.ucis[ply - 1] == opp.After) then
            local expected = opp.Expected or (opp.Search and opp.Search.best)
            if OpponentLabel and expected then
                pcall(function() OpponentLabel:Set("Played " .. session.ucis[ply] .. "   |   Expected " .. expected) end)
            end
        else
            if OpponentLabel then pcall(function() OpponentLabel:Set("Played " .. session.ucis[ply]) end) end
            if OpponentLineLabel then pcall(function() OpponentLineLabel:Set("") end) end
        end
    end

    local function runOpponentSearch(session, fen)
        local generation = Hub.Generation
        local ply = #session.ucis
        local function cancelled()
            return not Hub.Running or generation ~= Hub.Generation
                or not (S.OpponentAnalysis or S.EngineAlerts)
                or App.session ~= session or not isPlayableGame(session)
                or session.over or session:isMyTurn()
                or #session.ucis ~= ply or session.engine:getFen() ~= fen
        end
        local position = rebuildPosition(session, fen)
        local legalCount = #position:legalMoves()
        local fullmove = position.fullmove
        local side = position.side
        if S.EngineAlerts and AlertLabel then
            if fullmove <= 6 then pcall(function() AlertLabel:Set("Opening moves excluded") end)
            elseif legalCount <= 1 then pcall(function() AlertLabel:Set("Forced move excluded") end)
            elseif not Hub.OpponentStats then pcall(function() AlertLabel:Set("Waiting for a depth-4 comparison") end) end
        end
        local function onProgress(result)
            if cancelled() then return end
            showOpponentResult(result, fen, ply)
            if S.EngineAlerts and result.depth >= 4 then
                Hub.OpponentSample = {Session = session, Ply = ply, Fullmove = fullmove, LegalCount = legalCount, Side = side, Search = result}
            end
        end
        local result = analyse(fen, nil, {
            position = position,
            lines = S.EngineAlerts and 3 or 1,
            seconds = min(S.ThinkTime, 2),
            depth = S.Depth,
            slice = S.Slice,
            cancelled = cancelled,
            progress = onProgress,
        })
        if result and not cancelled() then
            onProgress(result)
            Hub.OpponentFen = fen
        end
    end

    --══════════════════════════ BOOK / PREDICTION ══════════════════════════
    local function storePrediction(result, ply)
        Hub.Prediction = nil
        if not S.InstantReply then return end
        for _, line in ipairs(result.lines or {}) do
            if line.moves[1] == result.best and line.moves[2] and line.moves[3] then
                Hub.Prediction = {BasePly = ply, Expected = line.moves[2], Reply = line.moves[3]}
                return
            end
        end
    end

    local function tryPredictedReply(session, fen)
        if not S.InstantReply then return false end
        local p = Hub.Prediction
        if not p or #session.ucis ~= p.BasePly + 2 then return false end
        if session.ucis[#session.ucis] ~= p.Expected then
            Hub.Prediction = nil
            return false
        end
        local move = session.engine:moveFromUci(p.Reply)
        if not move or move == 0 then
            Hub.Prediction = nil
            return false
        end
        Hub.Prediction = nil
        if S.Hints then markHint(p.Reply) end
        if S.AutoPlay then
            setStatus("Predicted reply " .. p.Reply)
            task.wait(0.05 + math.random() * 0.15)
            if App.session == session and not session.over and session:isMyTurn() and session.engine:getFen() == fen then
                playMove(session, fen, p.Reply)
            end
        end
        return true
    end

    local function tryBookMove(session, fen)
        if not S.OpeningBook or #session.ucis >= S.BookPlies then return false end
        if session.startFen and session.startFen ~= Engine.START_FEN then return false end
        local candidates = BOOK[table.concat(session.ucis, " ")]
        if not candidates then return false end
        local legal = {}
        for _, uci in ipairs(candidates) do
            local m = session.engine:moveFromUci(uci)
            if m and m ~= 0 then legal[#legal + 1] = uci end
        end
        if #legal == 0 then return false end
        local uci = legal[math.random(#legal)]
        local score = 0
        pcall(function() score = Bot.evaluate(session.engine) * session.engine.side end)
        Hub.ResultFen = fen
        updateResultLabels({best = uci, score = score, depth = 0, nodes = 0, elapsed = 0, book = true, lines = {{moves = {uci}, score = score}}})
        setStatus("Book move " .. uci)
        if S.Hints then markHint(uci) end
        if S.AutoPlay then
            task.wait(0.2 + math.random() * 0.5)
            if App.session == session and not session.over and session:isMyTurn() and session.engine:getFen() == fen then
                playMove(session, fen, uci)
            end
        end
        return true
    end

    --══════════════════════════ PLAY SEARCH ══════════════════════════
    local function checkLowTime(session)
        if not S.LowTimeAlert or Hub.LowTimeNotified then return end
        local t = getTimeLeft(session)
        if t > 0 and t < 15 then
            Hub.LowTimeNotified = true
            notify("Low time", string.format("%.0f seconds left on your clock.", t))
            playSound("alert")
        end
    end

    local function runPlaySearch(session, fen)
        local generation = Hub.Generation
        local function cancelled()
            return not Hub.Running or generation ~= Hub.Generation
                or App.session ~= session or not isMyTurnSafe(session)
                or session.engine:getFen() ~= fen
        end
        local think = S.ThinkTime
        if S.ClockAware then think = min(think, max(0.05, getTimeLeft(session) / S.TimeFraction)) end
        local started = clock()
        local delay = S.MinDelay + math.random() * max(0, S.MaxDelay - S.MinDelay)
        if S.ClockAware then delay = min(delay, getTimeLeft(session) * 0.12) end
        local result = analyse(fen, nil, {
            position = rebuildPosition(session, fen),
            seconds = think,
            depth = S.Depth,
            strength = S.Strength,
            lines = S.Lines,
            slice = S.Slice,
            cancelled = cancelled,
            progress = function(progress)
                if cancelled() then return end
                updateResultLabels(progress)
                if S.Hints then markHint(progress.best) end
            end,
        })
        if not result or cancelled() then return end
        updateResultLabels(result)
        Hub.ResultFen = fen
        setStatus(result.best or result.terminal or "No move")
        if S.Hints and result.best then markHint(result.best) end
        pushTimeline(result.score or 0)
        local myScore = (result.score or 0) * session.myColor
        if S.MateAlerts and abs(result.score or 0) > 29000 and Hub.LastMateFen ~= fen then
            Hub.LastMateFen = fen
            notify("Mate found", formatScore(result.score) .. " after " .. tostring(result.best))
            playSound("alert")
        end
        if S.DangerAlerts and myScore <= -400 and (Hub.LastMyScore or 0) > -400 then
            notify("Position critical", "Evaluation fell to " .. formatScore(result.score))
            playSound("alert")
        end
        Hub.LastMyScore = myScore
        expectedReply(result, #session.ucis)
        storePrediction(result, #session.ucis)
        if S.AutoPlay and result.best then
            local extra = 0
            if S.CaptureDelay > 0 then
                local okc, capture = pcall(function()
                    local m = session.engine:moveFromUci(result.best)
                    if not m or m == 0 then return false end
                    return session.engine.board[moveTo(m)] ~= 0 or moveFlag(m) == Engine.F_EP
                end)
                if okc and capture then extra = S.CaptureDelay end
            end
            local total = delay + extra
            if S.ClockAware then total = min(total, max(0.05, getTimeLeft(session) * 0.25)) end
            while clock() - started < total and S.AutoPlay and not cancelled() do
                task.wait(0.05)
            end
            if S.AutoPlay and not cancelled() then
                playMove(session, fen, result.best)
            end
        end
    end

    --══════════════════════════ PUZZLE SOLVER ══════════════════════════
    function Hub.SolvePuzzle()
        local session = App.session
        if not isPuzzleSession(session) then
            setPuzzleStatus("Open a puzzle first")
            return false
        end
        if session.pz.done or session.pz.wrong or session.over then
            setPuzzleStatus(session.pz.done and "Solved" or "Puzzle ended")
            return false
        end
        Hub.Manual = false
        resetAnalysis()
        Hub.PuzzleRequest = session
        setPuzzleStatus("Ready to solve")
        return true
    end

    local function runPuzzleSolver(session, fen)
        local generation = Hub.Generation
        local pz = session.pz
        local function cancelled()
            if not Hub.Running or Hub.Generation ~= generation or App.session ~= session
                or session.pz ~= pz or session.over or pz.done or pz.wrong or pz.busy or not session:isMyTurn() then
                return true
            end
            if session.engine:getFen() ~= fen then return true end
            return not (S.PuzzleAutoSolve or Hub.PuzzleRequest == session)
        end
        local solution = type(pz.sol) == "table" and pz.sol[pz.step] or false
        local function legalUci(uci)
            if type(uci) ~= "string" then return false end
            local move = session.engine:moveFromUci(uci)
            return move ~= nil and move ~= 0
        end
        if not legalUci(solution) then
            setPuzzleStatus("Searching for solution")
            local result = analyse(fen, nil, {
                position = rebuildPosition(session, fen),
                seconds = S.ThinkTime,
                depth = S.Depth,
                strength = 100,
                lines = 1,
                slice = S.Slice,
                cancelled = cancelled,
                progress = function(progress)
                    if cancelled() then return end
                    updateResultLabels(progress)
                    setPuzzleStatus("Searching depth " .. progress.depth)
                    if S.Hints then markHint(progress.best) end
                end,
            })
            if not result or cancelled() then return end
            updateResultLabels(result)
            solution = result.best
        end
        if cancelled() then return end
        Hub.PuzzleAttemptedFen = fen
        if legalUci(solution) then
            if PuzzleMoveLabel then pcall(function() PuzzleMoveLabel:Set(solution) end) end
            setPuzzleStatus("Playing " .. solution)
            local ok = App.onBoardMove(Engine.algToIndex64(solution:sub(1, 2)), Engine.algToIndex64(solution:sub(3, 4)), PROMO[solution:sub(5)] or 0, false)
            clearMarks()
            setPuzzleStatus(ok == true and "Waiting for puzzle response" or "Move rejected")
        else
            setPuzzleStatus("No legal solution found")
        end
    end

    --══════════════════════════ GAME OVER / MANUAL ══════════════════════════
    local function handleGameOver(session)
        if Hub.OverHandled then return end
        Hub.OverHandled = true
        local outcome, bucket = "Game ended", nil
        pcall(function()
            local engine = session.engine
            local moves = engine:legalMoves()
            if #moves == 0 then
                if engine:inCheck() then
                    if engine.side == session.myColor then
                        outcome, bucket = "Checkmate — you lost", "Losses"
                    else
                        outcome, bucket = "Checkmate — you won", "Wins"
                    end
                else
                    outcome, bucket = "Stalemate — draw", "Draws"
                end
            elseif engine.halfmove >= 100 or engine:repetitionCount() >= 3 or engine:insufficientMaterial() then
                outcome, bucket = "Draw", "Draws"
            elseif type(session.clocks) == "table" then
                local mine, theirs = session.clocks[session.myColor], session.clocks[-session.myColor]
                if type(mine) == "number" and mine <= 50 then
                    outcome, bucket = "Timeout — you lost", "Losses"
                elseif type(theirs) == "number" and theirs <= 50 then
                    outcome, bucket = "Opponent flagged — you won", "Wins"
                end
            end
        end)
        Stats.Games += 1
        if bucket then Stats[bucket] += 1 end
        saveStats()
        refreshStatsLabels()
        notify("Game over", outcome .. (bucket == "Wins" and "  🏆" or ""), 7)
        playSound(bucket == "Wins" and "alert" or "move")
    end

    local function analysePosition(fen, ucis)
        if Hub.Busy then
            setStatus("Stop the current search first")
            return
        end
        resetAnalysis()
        Hub.Manual = true
        Hub.Busy = true
        local generation = Hub.Generation
        setStatus("Analysing position")
        task.spawn(function()
            local ok, result = pcall(analyse, fen, ucis, {
                seconds = S.ThinkTime,
                depth = S.Depth,
                lines = S.Lines,
                slice = S.Slice,
                cancelled = function()
                    return not Hub.Running or Hub.Generation ~= generation
                end,
                progress = function(progress)
                    if Hub.Running and Hub.Generation == generation then
                        updateResultLabels(progress)
                    end
                end,
            })
            Hub.Busy = false
            if Hub.Running and Hub.Generation == generation then
                if ok and result then
                    updateResultLabels(result)
                    setStatus(result.best or result.terminal or "No move")
                elseif not ok then
                    setStatus("Position search failed")
                    warn("[Supjew Hub] " .. tostring(result))
                end
            end
        end)
    end

    local function playBestNow()
        local session = App.session
        if not isMyTurnSafe(session) then
            notify("Play best", "It is not your turn in a live game.")
            return
        end
        local fen = session.engine:getFen()
        if Hub.Result and Hub.ResultFen == fen and Hub.Result.best then
            playMove(session, fen, Hub.Result.best)
            return
        end
        if Hub.Busy then
            notify("Play best", "A search is running — try again in a moment.")
            return
        end
        Hub.Busy = true
        local generation = Hub.Generation
        task.spawn(function()
            local ok, result = pcall(analyse, fen, nil, {
                position = rebuildPosition(session, fen),
                seconds = 1.2, depth = 14, lines = 1, slice = S.Slice,
                cancelled = function()
                    return not Hub.Running or Hub.Generation ~= generation
                        or App.session ~= session or not isMyTurnSafe(session)
                        or session.engine:getFen() ~= fen
                end,
            })
            Hub.Busy = false
            if ok and result and result.best and App.session == session
                and not session.over and session:isMyTurn() and session.engine:getFen() == fen then
                updateResultLabels(result)
                Hub.ResultFen = fen
                playMove(session, fen, result.best)
            elseif not ok then
                warn("[Supjew Hub] " .. tostring(result))
            end
        end)
    end

    local function stopSearch()
        resetAnalysis()
        Hub.Manual = true
        setStatus("Stopped")
    end

    local function resumeAnalysis()
        Hub.Manual = false
        resetAnalysis()
    end

    local function panicStop()
        stopSearch()
        notify("Supjew Hub", "All searches stopped and overlays cleared.", 3)
    end

    --══════════════════════════ FEN / EXPORT / EXTRAS ══════════════════════════
    local function validFen(fen)
        local placement, stm, castle, ep, half, full = fen:match("^([prnbqkPRNBQK1-8/]+)%s+([wb])%s+([KQkq%-]+)%s+([a-h36%-]+)%s+(%d+)%s+(%d+)$")
        if not (placement and stm and castle and half and full) then return false end
        local ranks = string.split(placement, "/")
        if #ranks ~= 8 or #full > 8 or #half > 8 or tonumber(full) < 1 then return false end
        if castle ~= "-" and (castle == "" or not castle:match("^K?Q?k?q?$")) then return false end
        if ep ~= "-" and not ep:match(stm == "w" and "^[a-h]6$" or "^[a-h]3$") then return false end
        local kings = {K = 0, k = 0}
        for rankIndex, rank in ipairs(ranks) do
            local width = 0
            for i = 1, #rank do
                local ch = rank:sub(i, i)
                width += tonumber(ch) or 1
                if kings[ch] then kings[ch] += 1 end
                if (rankIndex == 1 or rankIndex == 8) and (ch == "p" or ch == "P") then return false end
            end
            if width ~= 8 then return false end
        end
        return kings.K == 1 and kings.k == 1
    end

    local function saveReport()
        local result = Hub.Result
        if not result then
            notify("Save report", "Run a search first.")
            return
        end
        local lines = {
            "Supjew Hub analysis report",
            "Best: " .. tostring(result.best),
            "Score: " .. formatScore(result.score or 0),
            string.format("Depth %d | %d nodes | %.2fs", result.depth or 0, result.nodes or 0, result.elapsed or 0),
        }
        for _, line in ipairs(result.lines or {}) do
            lines[#lines + 1] = formatScore(line.score) .. "  " .. table.concat(line.moves, " ")
        end
        local ok = pcall(function()
            writefile("SupjewHub_analysis_" .. os.time() .. ".txt", table.concat(lines, "\n"))
        end)
        notify("Save report", ok and "Saved to your workspace folder." or "writefile unavailable.")
    end

    local function rejoin()
        notify("Rejoin", "Teleporting back into this server...")
        local ok, err = pcall(function()
            TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, Players.LocalPlayer)
        end)
        if not ok then notify("Rejoin failed", tostring(err)) end
    end

    local function serverHop()
        notify("Server hop", "Looking for another server...")
        task.spawn(function()
            local ok, err = pcall(function()
                local url = string.format("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100", game.PlaceId)
                local data = HttpService:JSONDecode(game:HttpGet(url))
                local candidates = {}
                for _, server in ipairs(data and data.data or {}) do
                    if type(server) == "table" and server.id ~= game.JobId
                        and type(server.playing) == "number" and type(server.maxPlayers) == "number"
                        and server.playing < server.maxPlayers then
                        candidates[#candidates + 1] = server.id
                    end
                end
                if #candidates == 0 then error("No open servers found") end
                TeleportService:TeleportToPlaceInstance(game.PlaceId, candidates[math.random(#candidates)], Players.LocalPlayer)
            end)
            if not ok then notify("Server hop failed", tostring(err)) end
        end)
    end

    --══════════════════════════ UNLOAD ══════════════════════════
    function Hub.Unload()
        if not Hub.Running then return end
        Hub.Running = false
        resetAnalysis()
        for _, connection in ipairs(Hub.Connections) do
            pcall(function() connection:Disconnect() end)
        end
        table.clear(Hub.Connections)
        destroyEvalBar()
        applyFullbright(false)
        applyFpsBoost(false)
        saveStats()
        if Rayfield then pcall(function() Rayfield:Destroy() end) end
        if env.SupjewHubRoChess == Hub then env.SupjewHubRoChess = nil end
    end

    --══════════════════════════ RAYFIELD UI ══════════════════════════
    local function loadRayfield()
        local sources = {
            "https://sirius.menu/rayfield",
            "https://raw.githubusercontent.com/shlexware/Rayfield/main/source",
        }
        for _, url in ipairs(sources) do
            local ok, source = pcall(game.HttpGet, game, url)
            if ok and type(source) == "string" and #source > 0 then
                local ok2, chunk = pcall(loadstring, source)
                if ok2 and type(chunk) == "function" then
                    local ok3, lib = pcall(chunk)
                    if ok3 and type(lib) == "table" then return lib end
                end
            end
        end
        return nil
    end

    local function dropdownValue(option)
        if type(option) == "table" then return option[1] end
        return option
    end

    local function buildUI()
        Window = Rayfield:CreateWindow({
            Name = "Supjew Hub | RoChess",
            LoadingTitle = "Supjew Hub",
            LoadingSubtitle = "RoChess Assistant",
            Theme = "AmberGlow",
            ConfigurationSaving = {Enabled = true, FolderName = "SupjewHub", FileName = "RoChess"},
            Discord = {Enabled = false, Invite = "", RememberJoins = true},
            KeySystem = false,
        })

        local function makeToggle(tab, label, key)
            Elements[key] = tab:CreateToggle({
                Name = label,
                CurrentValue = S[key],
                Flag = "Supjew" .. key,
                Callback = function(value) setSetting(key, value == true) end,
            })
        end
        local function makeSlider(tab, label, key, lo, hi, inc, suffix, custom)
            Elements[key] = tab:CreateSlider({
                Name = label,
                Range = {lo, hi},
                Increment = inc,
                Suffix = suffix or "",
                CurrentValue = S[key],
                Flag = "Supjew" .. key,
                Callback = function(value) setSetting(key, value, custom) end,
            })
        end

        -- ── PLAY ──
        local playTab = Window:CreateTab("Play", 4483362458)
        playTab:CreateSection("Engine")
        Elements.Preset = playTab:CreateDropdown({
            Name = "Preset",
            Options = {"Bullet", "Quick", "Balanced", "Max", "Custom"},
            CurrentOption = {S.Preset},
            MultipleOptions = false,
            Flag = "SupjewPreset",
            Callback = function(option)
                if applyingPreset then return end
                local name = dropdownValue(option)
                if name == "Custom" then S.Preset = "Custom" else applyPreset(name) end
            end,
        })
        makeToggle(playTab, "Auto play", "AutoPlay")
        makeToggle(playTab, "Board hints (orange)", "Hints")
        makeSlider(playTab, "Depth limit", "Depth", 1, 32, 1, "", true)
        makeSlider(playTab, "Strength", "Strength", 25, 100, 1, "%", true)
        makeSlider(playTab, "Candidate lines", "Lines", 1, 3, 1, "", true)
        makeToggle(playTab, "Instant predicted reply", "InstantReply")
        makeToggle(playTab, "Opening book", "OpeningBook")
        makeSlider(playTab, "Book plies", "BookPlies", 2, 20, 1, " plies", true)
        StatusLabel = playTab:CreateLabel(Hub.Status or "Ready")
        playTab:CreateSection("Actions")
        playTab:CreateButton({Name = "Play best move now", Callback = playBestNow})
        playTab:CreateButton({Name = "Stop everything", Callback = panicStop})
        playTab:CreateButton({Name = "Resume analysis", Callback = resumeAnalysis})
        playTab:CreateSection("Keybinds")
        playTab:CreateKeybind({Name = "Play best move", CurrentKeybind = "G", HoldToInteract = false, Flag = "SupjewKeyPlay", Callback = playBestNow})
        playTab:CreateKeybind({
            Name = "Toggle auto play", CurrentKeybind = "P", HoldToInteract = false, Flag = "SupjewKeyAuto",
            Callback = function()
                local v = not S.AutoPlay
                setSetting("AutoPlay", v)
                if Elements.AutoPlay then pcall(Elements.AutoPlay.Set, Elements.AutoPlay, v) end
                notify("Auto play", v and "ON — Supjew will move for you." or "OFF", 3)
            end,
        })
        playTab:CreateKeybind({Name = "Panic stop", CurrentKeybind = "X", HoldToInteract = false, Flag = "SupjewKeyStop", Callback = panicStop})

        -- ── BOARD ──
        local boardTab = Window:CreateTab("Board", 4483362458)
        boardTab:CreateSection("Hint style")
        boardTab:CreateColorPicker({Name = "Hint color", Color = S.HintColor, Flag = "SupjewHintColor", Callback = function(color) setSetting("HintColor", color) end})
        boardTab:CreateColorPicker({Name = "Opponent arrow color", Color = S.OpponentColor, Flag = "SupjewOppColor", Callback = function(color) setSetting("OpponentColor", color) end})
        makeSlider(boardTab, "Arrow width", "ArrowWidth", 0.05, 0.4, 0.01, "", false)
        makeSlider(boardTab, "Square tint strength", "TintAlpha", 0.05, 0.8, 0.01, "", false)
        boardTab:CreateSection("Overlays")
        makeToggle(boardTab, "Threat map (my attacked pieces, red)", "ThreatMap")
        makeToggle(boardTab, "Target map (enemy pieces I attack, amber)", "TargetMap")
        makeToggle(boardTab, "Evaluation bar (draggable)", "EvalBar")
        makeSlider(boardTab, "Eval bar height", "EvalBarHeight", 160, 420, 10, "px", false)
        boardTab:CreateSection("Opponent")
        makeToggle(boardTab, "Opponent analysis", "OpponentAnalysis")
        OpponentLabel = boardTab:CreateLabel(S.OpponentAnalysis and "Waiting for opponent" or "Off")
        OpponentLineLabel = boardTab:CreateLabel("")
        boardTab:CreateSection("Move-pattern alerts")
        makeToggle(boardTab, "Engine-like play alerts", "EngineAlerts")
        makeSlider(boardTab, "Minimum analysed moves", "AlertMinMoves", 8, 30, 1, "", true)
        makeSlider(boardTab, "Match threshold", "AlertMatchRate", 80, 100, 1, "%", true)
        AlertLabel = boardTab:CreateLabel("Waiting for analysed moves")

        -- ── TIMING ──
        local timeTab = Window:CreateTab("Timing", 4483362458)
        timeTab:CreateSection("Search time")
        makeSlider(timeTab, "Think time", "ThinkTime", 0.1, 45, 0.1, "s", true)
        makeToggle(timeTab, "Clock-aware search", "ClockAware")
        makeSlider(timeTab, "Clock fraction (time ÷ n)", "TimeFraction", 4, 40, 1, "", true)
        makeSlider(timeTab, "CPU slice", "Slice", 0.002, 0.014, 0.001, "s", true)
        timeTab:CreateSection("Human-like delays")
        makeSlider(timeTab, "Min delay", "MinDelay", 0, 30, 0.1, "s", true)
        makeSlider(timeTab, "Max delay", "MaxDelay", 0, 30, 0.1, "s", true)
        makeSlider(timeTab, "Extra capture delay", "CaptureDelay", 0, 5, 0.1, "s", true)
        makeToggle(timeTab, "Low-time alert", "LowTimeAlert")
        makeToggle(timeTab, "Danger alert (losing)", "DangerAlerts")
        makeToggle(timeTab, "Mate-found alert", "MateAlerts")
        timeTab:CreateSection("Rematch")
        makeToggle(timeTab, "Auto new game", "AutoRematch")
        makeSlider(timeTab, "New game delay", "SearchDelay", 1, 20, 1, "s", true)
        Elements.RematchColor = timeTab:CreateDropdown({
            Name = "Bot rematch color",
            Options = {"Same", "White", "Black", "Random", "Alternate"},
            CurrentOption = {S.RematchColor},
            MultipleOptions = false,
            Flag = "SupjewRematchColor",
            Callback = function(option) setSetting("RematchColor", dropdownValue(option)) end,
        })
        timeTab:CreateInput({
            Name = "Bot name (blank = current)",
            PlaceholderText = "jasper",
            RemoveTextAfterFocusLost = false,
            Flag = "SupjewBotName",
            Callback = function(text) setSetting("BotName", text or "") end,
        })

        -- ── PUZZLE ──
        local puzzleTab = Window:CreateTab("Puzzle", 4483362458)
        puzzleTab:CreateSection("Solver")
        makeToggle(puzzleTab, "Auto solve", "PuzzleAutoSolve")
        puzzleTab:CreateButton({Name = "Solve current puzzle", Callback = function() Hub.SolvePuzzle() end})
        puzzleTab:CreateButton({
            Name = "Stop solving",
            Callback = function()
                setSetting("PuzzleAutoSolve", false)
                if Elements.PuzzleAutoSolve then pcall(Elements.PuzzleAutoSolve.Set, Elements.PuzzleAutoSolve, false) end
                Hub.PuzzleRequest = nil
                resetAnalysis()
                setPuzzleStatus("Stopped")
            end,
        })
        puzzleTab:CreateKeybind({Name = "Solve puzzle", CurrentKeybind = "K", HoldToInteract = false, Flag = "SupjewKeySolve", Callback = function() Hub.SolvePuzzle() end})
        puzzleTab:CreateSection("Current puzzle")
        PuzzleStatusLabel = puzzleTab:CreateLabel("Open a puzzle")
        PuzzleMoveLabel = puzzleTab:CreateLabel("")

        -- ── ANALYSIS ──
        local analysisTab = Window:CreateTab("Analysis", 4483362458)
        analysisTab:CreateSection("Position")
        local fenText = ""
        analysisTab:CreateInput({
            Name = "FEN",
            PlaceholderText = "Paste a position",
            RemoveTextAfterFocusLost = false,
            Callback = function(text) fenText = text end,
        })
        analysisTab:CreateButton({
            Name = "Analyse FEN",
            Callback = function()
                local trimmed = fenText:match("^%s*(.-)%s*$")
                if validFen(trimmed) then analysePosition(trimmed) else setStatus("Enter a valid FEN") end
            end,
        })
        analysisTab:CreateButton({
            Name = "Analyse board",
            Callback = function()
                local session = App.session
                if session and session.engine then
                    local plies = session.viewPly or #(session.ucis or {})
                    local ucis = table.create(plies)
                    for i = 1, plies do ucis[i] = session.ucis[i] end
                    analysePosition(session.startFen or Engine.START_FEN, ucis)
                end
            end,
        })
        analysisTab:CreateButton({Name = "Stop search", Callback = stopSearch})
        analysisTab:CreateButton({Name = "Resume analysis", Callback = resumeAnalysis})
        analysisTab:CreateButton({
            Name = "Copy FEN",
            Callback = function()
                local session = App.session
                if session and session.engine then copyText(session.engine:getFen()) end
            end,
        })
        analysisTab:CreateButton({
            Name = "Copy move list (UCI)",
            Callback = function()
                local session = App.session
                if session and type(session.ucis) == "table" and #session.ucis > 0 then
                    copyText(table.concat(session.ucis, " "))
                else
                    notify("Copy moves", "No moves recorded yet.")
                end
            end,
        })
        analysisTab:CreateSection("Candidate lines")
        SearchInfoLabel = analysisTab:CreateLabel("Search idle")
        for i = 1, 3 do LineLabels[i] = analysisTab:CreateLabel("") end
        TimelineLabel = analysisTab:CreateLabel("—")
        analysisTab:CreateButton({
            Name = "Copy variations",
            Callback = function()
                local out = {}
                for _, line in ipairs(Hub.Result and Hub.Result.lines or {}) do
                    out[#out + 1] = formatScore(line.score) .. "  " .. table.concat(line.moves, " ")
                end
                if #out > 0 then copyText(table.concat(out, "\n")) end
            end,
        })
        analysisTab:CreateButton({Name = "Save report to file", Callback = saveReport})

        -- ── EXTRAS ──
        local extrasTab = Window:CreateTab("Extras", 4483362458)
        extrasTab:CreateSection("Comfort")
        makeToggle(extrasTab, "Move & alert sounds", "Sounds")
        makeSlider(extrasTab, "Sound volume", "Volume", 0, 1, 0.05, "", false)
        makeToggle(extrasTab, "Anti-AFK", "AntiAfk")
        makeToggle(extrasTab, "Fullbright", "Fullbright")
        makeToggle(extrasTab, "FPS boost", "FpsBoost")
        extrasTab:CreateSection("Server")
        extrasTab:CreateButton({Name = "Rejoin server", Callback = rejoin})
        extrasTab:CreateButton({Name = "Server hop", Callback = serverHop})
        extrasTab:CreateSection("Stats")
        StatsParagraph = extrasTab:CreateParagraph({Title = "Your record", Content = "Loading..."})
        extrasTab:CreateButton({
            Name = "Reset stats",
            Callback = function()
                for k in pairs(Stats) do Stats[k] = 0 end
                saveStats()
                refreshStatsLabels()
                notify("Stats", "Record cleared.", 3)
            end,
        })
        extrasTab:CreateSection("Hub")
        extrasTab:CreateParagraph({
            Title = "Supjew Hub v" .. Hub.Version,
            Content = "Local Luau engine — nothing leaves your client. Orange hints, threat/target maps, eval bar, opening book, predicted replies, puzzle solver, opponent analysis, alerts, clock-aware timing, stats and more.\nKeybinds: G play best · P auto play · X stop · K solve.\nAssistance may violate RoChess rules — use at your own risk.",
        })
        extrasTab:CreateButton({Name = "Unload Supjew Hub", Callback = function() Hub.Unload() end})
    end

    --══════════════════════════ MAIN LOOP ══════════════════════════
    local function startMainLoop()
        task.spawn(function()
            local lastSession, overSince, rematchFired = nil, nil, false
            local lastPlies = -1
            while Hub.Running do
                local ok, err = pcall(function()
                    local session = App.session
                    if lastSession ~= session then
                        lastSession = session
                        overSince, rematchFired = nil, false
                        Hub.OpponentStats = nil
                        Hub.Prediction = nil
                        Hub.LowTimeNotified = false
                        Hub.OverHandled = false
                        Hub.PuzzleCounted = false
                        Hub.LastMyScore = nil
                        Hub.LastMateFen = nil
                        table.clear(timeline)
                        if TimelineLabel then pcall(function() TimelineLabel:Set("—") end) end
                        if AlertLabel then pcall(function() AlertLabel:Set("Waiting for analysed moves") end) end
                        if Hub.PuzzleRequest ~= session then Hub.PuzzleRequest = nil end
                        if not Hub.Manual then resetAnalysis() end
                        lastPlies = (session and type(session.ucis) == "table") and #session.ucis or -1
                    end

                    local plies = (session and type(session.ucis) == "table") and #session.ucis or 0
                    if lastPlies >= 0 and plies > lastPlies then playSound("move") end
                    lastPlies = plies

                    if evalGui and Hub.Result then updateEvalBar(Hub.Result) end
                    if session and (session.kind == "bot" or session.kind == "online") and session.engine then
                        paintThreats(session)
                    elseif #threatIds > 0 then
                        clearThreats()
                    end

                    if isPlayableGame(session) and session.over and S.AutoRematch
                        and not Hub.Manual and not (App.searching or App.joining) then
                        overSince = overSince or clock()
                        if not rematchFired and not Hub.Busy and clock() - overSince >= S.SearchDelay then
                            rematchFired = true
                            startRematch(session)
                            return
                        end
                    else
                        overSince = nil
                    end

                    if Hub.Manual or Hub.Busy then return end

                    if isPuzzleSession(session) then
                        local pz = session.pz
                        if pz.done or pz.wrong or session.over then
                            if pz.done and not Hub.PuzzleCounted then
                                Hub.PuzzleCounted = true
                                Stats.Puzzles += 1
                                saveStats()
                                refreshStatsLabels()
                                notify("Puzzle solved", "Clean solve. On to the next one.", 4)
                                playSound("alert")
                            end
                            Hub.PuzzleRequest = nil
                            clearMarks()
                            setPuzzleStatus(pz.done and "Solved" or "Puzzle ended")
                            setStatus(pz.done and "Puzzle solved" or "Puzzle ended")
                            return
                        elseif S.PuzzleAutoSolve or Hub.PuzzleRequest == session then
                            if pz.busy or not session:isMyTurn() then
                                setPuzzleStatus("Waiting for opponent")
                                return
                            end
                            local fen = session.engine:getFen()
                            if Hub.PuzzleAttemptedFen ~= fen then
                                Hub.Busy = true
                                local sok, serr = pcall(runPuzzleSolver, session, fen)
                                Hub.Busy = false
                                if not sok then
                                    Hub.PuzzleAttemptedFen = fen
                                    setPuzzleStatus("Solver error")
                                    warn("[Supjew Hub] " .. tostring(serr))
                                end
                            end
                        else
                            clearMarks()
                            setPuzzleStatus("Ready")
                            setStatus("Puzzle ready")
                            return
                        end
                    elseif isPlayableGame(session) then
                        if session.over then
                            handleGameOver(session)
                            clearMarks()
                            if (S.OpponentAnalysis or S.EngineAlerts) and session.engine.side == session.myColor then
                                reviewOpponentReply(session)
                            end
                            setStatus("Game over")
                            return
                        end
                        local fen = session.engine:getFen()
                        if session:isMyTurn() then
                            clearOpponentMark()
                            if S.OpponentAnalysis or S.EngineAlerts then reviewOpponentReply(session) end
                            checkLowTime(session)
                            if S.AutoPlay or S.Hints then
                                if Hub.ResultFen == fen then
                                    if S.Hints and Hub.Result then markHint(Hub.Result.best) end
                                    return
                                elseif Hub.AttemptedFen ~= fen then
                                    if tryPredictedReply(session, fen) then return end
                                    if tryBookMove(session, fen) then return end
                                    Hub.Busy = true
                                    setStatus("Searching")
                                    local sok, serr = pcall(runPlaySearch, session, fen)
                                    Hub.Busy = false
                                    if not sok then
                                        Hub.AttemptedFen = fen
                                        setStatus("Search error")
                                        warn("[Supjew Hub] " .. tostring(serr))
                                    end
                                end
                            else
                                clearMarks()
                                setStatus("Ready")
                                return
                            end
                        else
                            clearMarks(true)
                            setStatus("Opponent's turn")
                            local opp = Hub.OpponentResult
                            if not S.OpponentAnalysis or not opp or opp.Fen ~= fen then clearOpponentMark() end
                            if S.OpponentAnalysis and opp and opp.Fen == fen and opp.Search then
                                markOpponent(opp.Search.best)
                            end
                            if (S.OpponentAnalysis or S.EngineAlerts)
                                and Hub.OpponentFen ~= fen and Hub.OpponentAttemptedFen ~= fen then
                                if not Hub.OpponentResult or Hub.OpponentResult.Ply ~= #session.ucis then
                                    if OpponentLabel then pcall(function() OpponentLabel:Set("Analysing opponent") end) end
                                    if OpponentLineLabel then pcall(function() OpponentLineLabel:Set("") end) end
                                end
                                Hub.Busy = true
                                local sok, serr = pcall(runOpponentSearch, session, fen)
                                Hub.Busy = false
                                if not sok then
                                    Hub.OpponentAttemptedFen = fen
                                    if OpponentLabel then pcall(function() OpponentLabel:Set("Opponent search failed") end) end
                                    warn("[Supjew Hub] " .. tostring(serr))
                                end
                            end
                            return
                        end
                    else
                        clearMarks()
                        setStatus("Ready")
                        return
                    end
                end)
                if not ok then
                    warn("[Supjew Hub] " .. tostring(err))
                    task.wait(1)
                end
                task.wait(0.15)
            end
        end)
    end

    --══════════════════════════ BOOT ══════════════════════════
    local function boot()
        Rayfield = loadRayfield()
        assert(Rayfield, "Rayfield failed to load from all sources")
        buildUI()
        loadingConfig = true
        pcall(function() Rayfield:LoadConfiguration() end)
        loadingConfig = false
        if S.EvalBar then createEvalBar() end
        applyFullbright(S.Fullbright)
        applyFpsBoost(S.FpsBoost)

        local localPlayer = Players.LocalPlayer or Players.PlayerAdded:Wait()
        table.insert(Hub.Connections, localPlayer.Idled:Connect(function()
            if S.AntiAfk then
                pcall(function()
                    VirtualUser:CaptureController()
                    VirtualUser:ClickButton2(Vector2.new())
                end)
            end
        end))
        table.insert(Hub.Connections, UserInputService.InputChanged:Connect(function(input)
            if evalDragging and evalFrame
                and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
                local delta = input.Position - evalDragStart
                evalFrame.Position = UDim2.new(
                    evalDragPos.X.Scale, evalDragPos.X.Offset + delta.X,
                    evalDragPos.Y.Scale, evalDragPos.Y.Offset + delta.Y
                )
            end
        end))

        refreshStatsLabels()
        startMainLoop()
        notify("Supjew Hub", "Loaded. Orange hints are on — flip Auto play in the Play tab. Keybinds: G / P / X / K.", 7)
        print("[Supjew Hub] RoChess assistant loaded — Rayfield edition")
    end

    local ok, err = pcall(boot)
    if not ok then
        warn("[Supjew Hub] Startup failed: " .. tostring(err))
        Hub.Unload()
    end
else
    warn("[Supjew Hub] Open RoChess before running this script.")
    return
end