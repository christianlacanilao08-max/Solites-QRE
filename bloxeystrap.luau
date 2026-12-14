--[=[
Bloxeystrap v4.0 - Roblox FastFlag, Potato Mode & JSON Strap
UI Library: WindUI by Footagesus (https://github.com/Footagesus/WindUI)

v4.0 Highlights:
  - Undo/Redo flag history, debounced autosave, JSON sanitization & backup rotation
  - Auto Performance Governor (FPS-driven live tiers with hysteresis)
  - Benchmark Suite (avg / min / max / 1% lows, history file, export)
  - Draggable HUD v2 with live FPS sparkline + session statistics
  - Freecam (hotkey, WASD + Space/Ctrl, RMB look, speed & sens sliders)
  - Searchable FastFlag Catalog + Active Flag Browser (remove/inspect/copy)
  - Paginated Server Browser, JobId join, teleport queue support
  - Reversible World Sound Mute, Lighting Color Lock, fixed Gray Sky / Potato restore
  - Diagnostics report + activity log export, Panic Restore & full Unload
  - Every callback, adapter and API guarded; connection & restorer registries
]=]

-- ============================================================
-- SERVICES & PLAYER
-- ============================================================
local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local TeleportService = game:GetService("TeleportService")
local Stats = game:GetService("Stats")
local Workspace = game:GetService("Workspace")
local GuiService = game:GetService("GuiService")
local VirtualUser = game:GetService("VirtualUser")
local CoreGui = game:GetService("CoreGui")
local UserInputService = game:GetService("UserInputService")
local SoundService = game:GetService("SoundService")

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
	local t0 = os.clock()
	while not LocalPlayer and os.clock() - t0 < 10 do
		LocalPlayer = Players.LocalPlayer
		task.wait(0.1)
	end
end

-- ============================================================
-- WINDUI (guarded load)
-- ============================================================
local okUI, WindUI = pcall(function()
	return loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()
end)
if not okUI or type(WindUI) ~= "table" then
	warn("[Bloxeystrap] WindUI failed to load: " .. tostring(WindUI))
	return
end

-- ============================================================
-- EXECUTOR CAPABILITIES
-- ============================================================
local hasSetFFlag = type(setfflag) == "function"
local hasGetFFlag = type(getfflag) == "function"
local hasSetFpsCap = type(setfpscap) == "function"
local hasClipboard = type(setclipboard) == "function"
local hasGetClipboard = type(getclipboard) == "function"
local hasFileIO = type(writefile) == "function" and type(readfile) == "function" and type(isfile) == "function"
local hasDelFile = type(delfile) == "function"
local hasFolders = type(makefolder) == "function" and type(isfolder) == "function"
local hasListFiles = type(listfiles) == "function"
local hasQueue = type(queue_on_teleport) == "function" or type(queueonteleport) == "function"
local queueFunc = (type(queue_on_teleport) == "function" and queue_on_teleport)
	or (type(queueonteleport) == "function" and queueonteleport) or nil

local executorName = "Unknown"
pcall(function()
	if type(identifyexecutor) == "function" then
		executorName = tostring(identifyexecutor())
	elseif type(getexecutorname) == "function" then
		executorName = tostring(getexecutorname())
	end
end)

-- ============================================================
-- PATHS
-- ============================================================
local ROOT_FOLDER = "Bloxeystrap"
local SETTINGS_FOLDER = ROOT_FOLDER .. "/ClientSettings"
local PROFILES_FOLDER = ROOT_FOLDER .. "/Profiles"
local CLIENT_SETTINGS_PATH = SETTINGS_FOLDER .. "/ClientAppSettings.json"
local IMPORT_JSON_PATH = ROOT_FOLDER .. "/import.json"
local AUTOLOAD_PATH = ROOT_FOLDER .. "/autoload.txt"
local BENCH_PATH = ROOT_FOLDER .. "/benchmarks.json"
local REPORT_PATH = ROOT_FOLDER .. "/diagnostics.txt"
local LOG_PATH = ROOT_FOLDER .. "/activity.log"

local function ensureFolders()
	if not hasFolders then return end
	if not isfolder(ROOT_FOLDER) then makefolder(ROOT_FOLDER) end
	if not isfolder(SETTINGS_FOLDER) then makefolder(SETTINGS_FOLDER) end
	if not isfolder(PROFILES_FOLDER) then makefolder(PROFILES_FOLDER) end
end
ensureFolders()

-- ============================================================
-- CORE UTILITIES
-- ============================================================
local function notify(title, content, icon, duration)
	pcall(function()
		WindUI:Notify({ Title = title, Content = content, Icon = icon or "info", Duration = duration or 4 })
	end)
end

local ActivityLog = {}
local function logEvent(action)
	table.insert(ActivityLog, os.date("!%H:%M:%S") .. "  " .. tostring(action))
	if #ActivityLog > 200 then table.remove(ActivityLog, 1) end
end

local function trim(s)
	return (tostring(s):match("^%s*(.-)%s*$"))
end

local function toBool(v)
	return v == true or v == "True" or v == "true"
end

-- WindUI method adapter: tries several known method names safely
local function callMethod(obj, names, ...)
	if obj == nil then return false end
	for _, name in ipairs(names) do
		local ok, f = pcall(function() return obj[name] end)
		if ok and type(f) == "function" then
			local ok2 = pcall(f, obj, ...)
			if ok2 then return true end
		end
	end
	return false
end
local function setToggle(el, v) return callMethod(el, { "Set", "SetValue", "Update", "SetState" }, v) end
local function setSlider(el, v) return callMethod(el, { "Set", "SetValue", "Update" }, v) end
local function setDesc(el, txt)
	if callMethod(el, { "SetDesc", "SetDescription" }, txt) then return end
	pcall(function() el.Desc = txt end)
end
local function refreshDropdown(el, values)
	callMethod(el, { "Refresh", "SetValues", "UpdateValues", "Reload" }, values)
end
local function setCodeEl(el, code)
	if callMethod(el, { "SetCode" }, code) then return end
	if callMethod(el, { "Set" }, code) then return end
	setDesc(el, code)
end

-- Connection & restorer registries (for Panic / Unload)
local AllConnections = {}
local function connect(signal, fn)
	local ok, conn = pcall(function() return signal:Connect(fn) end)
	if ok and conn then
		table.insert(AllConnections, conn)
		return conn
	end
	return nil
end
local Restorers = {}
local FeatureToggles = {}

-- ============================================================
-- STATE & FORWARD DECLARATIONS
-- ============================================================
local ActiveFlags = {}
local UIControls = {}
local isSyncingUI = false
local uiReady = false
local refreshAll            -- assigned after UI build
local refreshStatus         -- assigned after UI build
local refreshQueued = false

local Window, StatusParagraph, SessionParagraph, GovernorParagraph, BenchParagraph
local ProfileDropdown, ServerDropdown, ServerStatusParagraph
local CatalogDropdown, CatalogDesc, FlagBrowserDropdown
local selectedFlagKey = "(none)"

local function requestRefresh()
	if not uiReady or refreshQueued then return end
	refreshQueued = true
	task.defer(function()
		refreshQueued = false
		if uiReady and refreshAll then pcall(refreshAll) end
	end)
end

-- ============================================================
-- VISUAL & ENGINE CACHE
-- ============================================================
local VisualCache = {
	PotatoActive = false,
	PotatoGen = 0,
	DescendantConn = nil,
	GrayActive = false,
	Materials = {},
	CastShadows = {},
	Reflectances = {},
	MeshTextures = {},
	EffectsEnabled = {},
	Transparencies = {},
	AtmosphereDensity = {},
	SkyBackup = nil,
	OrigGlobalShadows = Lighting.GlobalShadows,
	OrigShadowSoftness = Lighting.ShadowSoftness,
	OrigFogEnd = Lighting.FogEnd,
	OrigFogColor = Lighting.FogColor,
	OrigBrightness = Lighting.Brightness,
	OrigAmbient = Lighting.Ambient,
	OrigOutdoorAmbient = Lighting.OutdoorAmbient,
	OrigClockTime = Lighting.ClockTime,
	OrigTerrainDecoration = nil,
	OrigWaterWaveSize = nil,
	OrigWaterReflectance = nil,
	OrigMaxZoom = LocalPlayer and LocalPlayer.CameraMaxZoomDistance or 128,
	OrigOcclusionMode = LocalPlayer and LocalPlayer.DevCameraOcclusionMode or Enum.DevCameraOcclusionMode.Zoom,
	OrigMouseLock = LocalPlayer and LocalPlayer.DevEnableMouseLock or true,
}
pcall(function()
	if Workspace.Terrain then
		VisualCache.OrigTerrainDecoration = Workspace.Terrain.Decoration
		VisualCache.OrigWaterWaveSize = Workspace.Terrain.WaterWaveSize
		VisualCache.OrigWaterReflectance = Workspace.Terrain.WaterReflectance
	end
end)

-- ============================================================
-- PRESETS & FASTFLAG CATALOG
-- ============================================================
local Presets = {
	["Max FPS (Esports)"] = {
		DFIntTaskSchedulerTargetFps = 240,
		FFlagDisablePostFx = true,
		DFIntTextureQualityOverride = 1,
		FIntRenderShadowIntensity = 0,
		FIntFRMMinGrassDistance = 0,
		FIntFRMMaxGrassDistance = 0,
		DFIntCSGLevelOfDetailSwitchingDistance = 0,
		DFIntCSGLevelOfDetailSwitchingDistanceL12 = 0,
		DFIntCSGLevelOfDetailSwitchingDistanceL23 = 0,
		DFIntCSGLevelOfDetailSwitchingDistanceL34 = 0,
		DFIntMaxFrameBufferSize = 4,
		FFlagDebugDisableTelemetryV2Counter = true,
		FFlagDebugDisableTelemetryV2Event = true,
		FFlagDebugDisableTelemetryV2Stat = true,
		FFlagDebugSkyGray = false,
	},
	["Balanced"] = {
		DFIntTaskSchedulerTargetFps = 144,
		FFlagDisablePostFx = false,
		DFIntTextureQualityOverride = 2,
		FIntRenderShadowIntensity = 1,
		FIntFRMMinGrassDistance = 50,
		FIntFRMMaxGrassDistance = 150,
		DFIntCSGLevelOfDetailSwitchingDistance = 250,
		DFIntCSGLevelOfDetailSwitchingDistanceL12 = 500,
		DFIntCSGLevelOfDetailSwitchingDistanceL23 = 750,
		DFIntCSGLevelOfDetailSwitchingDistanceL34 = 1000,
		DFIntMaxFrameBufferSize = 4,
		FFlagDebugSkyGray = false,
	},
	["Ultra Visuals"] = {
		DFIntTaskSchedulerTargetFps = 120,
		FFlagDisablePostFx = false,
		DFIntTextureQualityOverride = 3,
		FIntRenderShadowIntensity = 1,
		FIntFRMMinGrassDistance = 100,
		FIntFRMMaxGrassDistance = 250,
		FFlagDebugSkyGray = false,
	},
	["Potato Mode (Extreme FPS)"] = {
		DFIntTaskSchedulerTargetFps = 360,
		FFlagDisablePostFx = true,
		DFIntTextureQualityOverride = 0,
		FIntDebugTextureManagerSkipMips = -1,
		DFIntTextureCompositorActiveJobs = 0,
		FIntRenderShadowIntensity = 0,
		FIntFRMMinGrassDistance = 0,
		FIntFRMMaxGrassDistance = 0,
		DFIntCSGLevelOfDetailSwitchingDistance = 0,
		DFIntCSGLevelOfDetailSwitchingDistanceL12 = 0,
		DFIntCSGLevelOfDetailSwitchingDistanceL23 = 0,
		DFIntCSGLevelOfDetailSwitchingDistanceL34 = 0,
		DFIntMaxFrameBufferSize = 2,
		FFlagDebugSkyGray = true,
		FFlagDebugDisableTelemetryV2Counter = true,
		FFlagDebugDisableTelemetryV2Event = true,
		FFlagDebugDisableTelemetryV2Stat = true,
		BloxeyPotatoLive = true,
	},
	["Battery Saver (60 FPS)"] = {
		DFIntTaskSchedulerTargetFps = 60,
		FFlagDisablePostFx = true,
		DFIntTextureQualityOverride = 1,
		FIntRenderShadowIntensity = 0,
		FIntFRMMinGrassDistance = 0,
		FIntFRMMaxGrassDistance = 0,
		DFIntMaxFrameBufferSize = 2,
		FFlagDebugDisableTelemetryV2Counter = true,
		FFlagDebugDisableTelemetryV2Event = true,
		FFlagDebugDisableTelemetryV2Stat = true,
	},
}
local PresetOrder = { "Max FPS (Esports)", "Balanced", "Ultra Visuals", "Potato Mode (Extreme FPS)", "Battery Saver (60 FPS)" }

local Catalog = {
	{ name = "DFIntTaskSchedulerTargetFps", kind = "number", default = 240, desc = "Target FPS cap for the task scheduler. Also applied live via setfpscap when supported." },
	{ name = "FFlagDisablePostFx", kind = "bool", default = true, desc = "Disables Bloom, Blur, SunRays and ColorCorrection post-processing." },
	{ name = "DFIntTextureQualityOverride", kind = "number", default = 1, desc = "Forces texture quality (0 = lowest, 3 = highest). Lower = less VRAM, faster loads." },
	{ name = "FIntDebugTextureManagerSkipMips", kind = "number", default = -1, desc = "Skips high-resolution texture mips. -1 = most aggressive. Combined with texture 0 triggers Potato heuristic." },
	{ name = "DFIntTextureCompositorActiveJobs", kind = "number", default = 0, desc = "Limits concurrent texture compositing jobs (layered clothing). 0 = minimal work." },
	{ name = "FIntRenderShadowIntensity", kind = "number", default = 0, desc = "Shadow intensity. 0 disables dynamic shadows entirely." },
	{ name = "FIntFRMMinGrassDistance", kind = "number", default = 0, desc = "Minimum draw distance for 3D terrain grass." },
	{ name = "FIntFRMMaxGrassDistance", kind = "number", default = 0, desc = "Maximum draw distance for 3D terrain grass. 0 = grass off." },
	{ name = "DFIntCSGLevelOfDetailSwitchingDistance", kind = "number", default = 0, desc = "CSG (union) LOD switching distance. 0 = lowest detail sooner." },
	{ name = "DFIntCSGLevelOfDetailSwitchingDistanceL12", kind = "number", default = 0, desc = "CSG LOD transition L1->L2 distance." },
	{ name = "DFIntCSGLevelOfDetailSwitchingDistanceL23", kind = "number", default = 0, desc = "CSG LOD transition L2->L3 distance." },
	{ name = "DFIntCSGLevelOfDetailSwitchingDistanceL34", kind = "number", default = 0, desc = "CSG LOD transition L3->L4 distance." },
	{ name = "DFIntMaxFrameBufferSize", kind = "number", default = 4, desc = "Maximum queued frames. Lower = less input latency, higher = smoother frametimes." },
	{ name = "FFlagDebugSkyGray", kind = "bool", default = true, desc = "Replaces the skybox with a flat gray sky (also applied live)." },
	{ name = "FFlagDebugDisableTelemetryV2Counter", kind = "bool", default = true, desc = "Disables V2 counter telemetry reporting." },
	{ name = "FFlagDebugDisableTelemetryV2Event", kind = "bool", default = true, desc = "Disables V2 event telemetry reporting." },
	{ name = "FFlagDebugDisableTelemetryV2Stat", kind = "bool", default = true, desc = "Disables V2 stat telemetry reporting." },
	{ name = "FFlagDebugGraphicsPreferD3D11", kind = "bool", default = false, desc = "Prefers Direct3D 11 renderer. Requires rejoin to take effect." },
	{ name = "FFlagDebugGraphicsPreferD3D11FL10", kind = "bool", default = false, desc = "Prefers Direct3D 10 feature level. Requires rejoin." },
	{ name = "FFlagDebugGraphicsPreferVulkan", kind = "bool", default = false, desc = "Prefers Vulkan renderer. Requires rejoin." },
	{ name = "FFlagDebugGraphicsPreferOpenGL", kind = "bool", default = false, desc = "Prefers OpenGL renderer. Requires rejoin." },
}

-- ============================================================
-- JSON & FLAG FILE HELPERS
-- ============================================================
local function formatFlagValue(val)
	if type(val) == "boolean" then
		return val and "True" or "False"
	end
	return tostring(val)
end

local function stripFlagPrefix(flagName)
	return flagName
		:gsub("^DFFlag", "")
		:gsub("^FFlag", "")
		:gsub("^DFInt", "")
		:gsub("^FInt", "")
		:gsub("^DFString", "")
		:gsub("^FString", "")
end

local function applySingleFFlag(flagName, flagValue)
	ActiveFlags[flagName] = flagValue
	if hasSetFFlag and flagName ~= "BloxeyPotatoLive" then
		local formatted = formatFlagValue(flagValue)
		local stripped = stripFlagPrefix(flagName)
		pcall(setfflag, flagName, formatted)
		if stripped ~= flagName then
			pcall(setfflag, stripped, formatted)
		end
	end
end

-- Validates imported tables: scalars only, normalizes "True"/"False", rejects inf/nan
local function sanitizeFlagTable(t)
	local out, skipped = {}, 0
	for k, v in pairs(t) do
		if type(k) == "string" and k ~= "" then
			local tv = type(v)
			if tv == "boolean" then
				out[k] = v
			elseif tv == "number" then
				if v == v and v ~= math.huge and v ~= -math.huge then
					out[k] = v
				else
					skipped += 1
				end
			elseif tv == "string" then
				local low = v:lower()
				if low == "true" then out[k] = true
				elseif low == "false" then out[k] = false
				elseif tonumber(v) then out[k] = tonumber(v)
				else out[k] = v end
			else
				skipped += 1
			end
		else
			skipped += 1
		end
	end
	return out, skipped
end

local function encodePrettyJSON(tbl)
	local keys = {}
	for k in pairs(tbl) do
		if k ~= "BloxeyPotatoLive" then table.insert(keys, k) end
	end
	table.sort(keys)
	if #keys == 0 then return "{}" end
	local lines = { "{" }
	for i, k in ipairs(keys) do
		local comma = (i < #keys) and "," or ""
		local okEnc, enc = pcall(HttpService.JSONEncode, HttpService, tbl[k])
		if okEnc then
			table.insert(lines, string.format("  %s: %s%s", HttpService:JSONEncode(k), enc, comma))
		end
	end
	-- fix trailing comma if last entry was skipped
	if lines[#lines]:sub(-1) == "," then lines[#lines] = lines[#lines]:sub(1, -2) end
	table.insert(lines, "}")
	return table.concat(lines, "\n")
end

local function saveClientAppSettings()
	if not hasFileIO then return false, "writefile() not supported." end
	ensureFolders()
	-- backup rotation: keep one .bak of the previous file
	pcall(function()
		if isfile(CLIENT_SETTINGS_PATH) then
			writefile(CLIENT_SETTINGS_PATH .. ".bak", readfile(CLIENT_SETTINGS_PATH))
		end
	end)
	local ok, err = pcall(writefile, CLIENT_SETTINGS_PATH, encodePrettyJSON(ActiveFlags))
	return ok, ok and CLIENT_SETTINGS_PATH or tostring(err)
end

-- Debounced autosave (slider spam safe)
local autosaveToken = 0
local function queueAutosave()
	if not hasFileIO then return end
	autosaveToken += 1
	local myToken = autosaveToken
	task.delay(1.5, function()
		if myToken == autosaveToken and uiReady then
			saveClientAppSettings()
		end
	end)
end

local function getFlagCount()
	local c = 0
	for k in pairs(ActiveFlags) do
		if k ~= "BloxeyPotatoLive" then c += 1 end
	end
	return c
end

local function getLivePing()
	local ping = 0
	pcall(function()
		local net = Stats:FindFirstChild("Network")
		local serverStats = net and net:FindFirstChild("ServerStatsItem")
		local dataPing = serverStats and serverStats:FindFirstChild("Data Ping")
		if dataPing then ping = math.round(dataPing:GetValue()) end
	end)
	return ping
end

local function refreshJsonViewer()
	if not UIControls.JsonViewer then return end
	pcall(setCodeEl, UIControls.JsonViewer, encodePrettyJSON(ActiveFlags))
end

-- ============================================================
-- LIVE POTATO MODE ENGINE v2 (fully reversible, generation-safe)
-- ============================================================
local function optimizeInstanceForPotato(inst)
	if inst == Workspace.Terrain then return end
	if inst:IsA("BasePart") then
		if VisualCache.Materials[inst] == nil then
			VisualCache.Materials[inst] = inst.Material
			VisualCache.CastShadows[inst] = inst.CastShadow
			VisualCache.Reflectances[inst] = inst.Reflectance
		end
		inst.Material = Enum.Material.SmoothPlastic
		inst.CastShadow = false
		inst.Reflectance = 0
		if inst:IsA("MeshPart") and VisualCache.MeshTextures[inst] == nil then
			VisualCache.MeshTextures[inst] = inst.TextureID
			inst.TextureID = ""
		end
	elseif inst:IsA("SpecialMesh") then
		if VisualCache.MeshTextures[inst] == nil then
			VisualCache.MeshTextures[inst] = inst.TextureId
			inst.TextureId = ""
		end
	elseif inst:IsA("Decal") or inst:IsA("Texture") then
		if VisualCache.Transparencies[inst] == nil then
			VisualCache.Transparencies[inst] = inst.Transparency
		end
		inst.Transparency = 1
	elseif inst:IsA("ParticleEmitter") or inst:IsA("Trail") or inst:IsA("Beam")
		or inst:IsA("Fire") or inst:IsA("Smoke") or inst:IsA("Sparkles") then
		if VisualCache.EffectsEnabled[inst] == nil then
			VisualCache.EffectsEnabled[inst] = inst.Enabled
		end
		inst.Enabled = false
	end
end

local function setLivePotatoMode(enabled)
	if enabled == VisualCache.PotatoActive then return end
	VisualCache.PotatoActive = enabled
	VisualCache.PotatoGen += 1
	local gen = VisualCache.PotatoGen

	if enabled then
		Lighting.GlobalShadows = false
		Lighting.ShadowSoftness = 0
		for _, fx in ipairs(Lighting:GetChildren()) do
			if fx:IsA("PostEffect") then
				if VisualCache.EffectsEnabled[fx] == nil then VisualCache.EffectsEnabled[fx] = fx.Enabled end
				fx.Enabled = false
			elseif fx:IsA("Atmosphere") then
				if VisualCache.AtmosphereDensity[fx] == nil then VisualCache.AtmosphereDensity[fx] = fx.Density end
				fx.Density = 0
			end
		end
		pcall(function()
			if Workspace.Terrain then
				Workspace.Terrain.Decoration = false
				Workspace.Terrain.WaterWaveSize = 0
				Workspace.Terrain.WaterReflectance = 0
			end
		end)
		pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
		task.spawn(function()
			local descendants = Workspace:GetDescendants()
			for i, inst in ipairs(descendants) do
				if VisualCache.PotatoGen ~= gen then return end
				pcall(optimizeInstanceForPotato, inst)
				if i % 400 == 0 then task.wait() end
			end
		end)
		if not VisualCache.DescendantConn then
			VisualCache.DescendantConn = connect(Workspace.DescendantAdded, function(inst)
				if VisualCache.PotatoActive then pcall(optimizeInstanceForPotato, inst) end
			end)
		end
	else
		if VisualCache.DescendantConn then
			VisualCache.DescendantConn:Disconnect()
			VisualCache.DescendantConn = nil
		end
		Lighting.GlobalShadows = VisualCache.OrigGlobalShadows
		Lighting.ShadowSoftness = VisualCache.OrigShadowSoftness
		for fx, dens in pairs(VisualCache.AtmosphereDensity) do
			if fx and fx.Parent then pcall(function() fx.Density = dens end) end
		end
		pcall(function()
			if Workspace.Terrain then
				if VisualCache.OrigTerrainDecoration ~= nil then
					Workspace.Terrain.Decoration = VisualCache.OrigTerrainDecoration
				end
				if VisualCache.OrigWaterWaveSize ~= nil then
					Workspace.Terrain.WaterWaveSize = VisualCache.OrigWaterWaveSize
				end
				if VisualCache.OrigWaterReflectance ~= nil then
					Workspace.Terrain.WaterReflectance = VisualCache.OrigWaterReflectance
				end
			end
		end)
		pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Automatic end)
		task.spawn(function()
			local count = 0
			for inst, mat in pairs(VisualCache.Materials) do
				if VisualCache.PotatoGen ~= gen then return end
				if inst and inst.Parent then
					pcall(function()
						inst.Material = mat
						inst.CastShadow = VisualCache.CastShadows[inst]
						inst.Reflectance = VisualCache.Reflectances[inst]
					end)
				end
				count += 1
				if count % 400 == 0 then task.wait() end
			end
			for inst, tex in pairs(VisualCache.MeshTextures) do
				if VisualCache.PotatoGen ~= gen then return end
				if inst and inst.Parent then pcall(function()
					if inst:IsA("MeshPart") then inst.TextureID = tex else inst.TextureId = tex end
				end) end
			end
			for inst, trans in pairs(VisualCache.Transparencies) do
				if VisualCache.PotatoGen ~= gen then return end
				if inst and inst.Parent then pcall(function() inst.Transparency = trans end) end
			end
			for inst, en in pairs(VisualCache.EffectsEnabled) do
				if VisualCache.PotatoGen ~= gen then return end
				if inst and inst.Parent then pcall(function() inst.Enabled = en end) end
			end
			table.clear(VisualCache.Materials)
			table.clear(VisualCache.CastShadows)
			table.clear(VisualCache.Reflectances)
			table.clear(VisualCache.MeshTextures)
			table.clear(VisualCache.Transparencies)
			table.clear(VisualCache.EffectsEnabled)
			table.clear(VisualCache.AtmosphereDensity)
		end)
	end
end
table.insert(Restorers, function() setLivePotatoMode(false) end)

-- ============================================================
-- GRAY SKY v2 (restores FogColor correctly)
-- ============================================================
local function setGraySkyLive(enabled)
	if enabled then
		if VisualCache.GrayActive then return end
		VisualCache.GrayActive = true
		local existingSky = Lighting:FindFirstChildOfClass("Sky")
		if existingSky then
			VisualCache.SkyBackup = existingSky:Clone()
			existingSky:Destroy()
		end
		Lighting.FogColor = Color3.fromRGB(165, 165, 165)
		Lighting.OutdoorAmbient = Color3.fromRGB(150, 150, 150)
	else
		if not VisualCache.GrayActive then return end
		VisualCache.GrayActive = false
		if VisualCache.SkyBackup and not Lighting:FindFirstChildOfClass("Sky") then
			VisualCache.SkyBackup:Clone().Parent = Lighting
		end
		VisualCache.SkyBackup = nil
		Lighting.FogColor = VisualCache.OrigFogColor
		Lighting.OutdoorAmbient = VisualCache.OrigOutdoorAmbient
	end
end
table.insert(Restorers, function() setGraySkyLive(false) end)

-- ============================================================
-- LIVE VISUAL RECONCILIATION (single source of truth)
-- ============================================================
local function resolvePotato()
	local pseudo = ActiveFlags.BloxeyPotatoLive
	if pseudo ~= nil then return toBool(pseudo) end
	return tonumber(ActiveFlags.DFIntTextureQualityOverride) == 0
		and tonumber(ActiveFlags.FIntDebugTextureManagerSkipMips) == -1
end

local function reconcileLiveVisuals()
	-- FPS cap (0 = uncapped when flag absent)
	if hasSetFpsCap then
		pcall(setfpscap, tonumber(ActiveFlags.DFIntTaskSchedulerTargetFps) or 0)
	end
	-- Potato first (it owns postfx/shadows while active)
	local potato = resolvePotato()
	setLivePotatoMode(potato)
	-- PostFX
	if not potato then
		local disablePost = ActiveFlags.FFlagDisablePostFx
		for _, fx in ipairs(Lighting:GetChildren()) do
			if fx:IsA("PostEffect") then
				if disablePost ~= nil then
					fx.Enabled = not toBool(disablePost)
				else
					local cached = VisualCache.EffectsEnabled[fx]
					if cached ~= nil then fx.Enabled = cached else fx.Enabled = true end
				end
			end
		end
		-- Shadows
		local si = ActiveFlags.FIntRenderShadowIntensity
		if si ~= nil then
			Lighting.GlobalShadows = (tonumber(si) or 1) > 0
		else
			Lighting.GlobalShadows = VisualCache.OrigGlobalShadows
		end
	end
	-- Grass / terrain decoration
	pcall(function()
		if Workspace.Terrain then
			local gd = ActiveFlags.FIntFRMMaxGrassDistance
			if gd ~= nil then
				Workspace.Terrain.Decoration = (tonumber(gd) or 150) > 0
			elseif VisualCache.OrigTerrainDecoration ~= nil and not potato then
				Workspace.Terrain.Decoration = VisualCache.OrigTerrainDecoration
			end
		end
	end)
	-- Gray sky
	setGraySkyLive(toBool(ActiveFlags.FFlagDebugSkyGray))
end

-- ============================================================
-- FLAG ENGINE: UNDO / REDO / COMMIT
-- ============================================================
local UndoStack, RedoStack = {}, {}

local function pushUndo()
	table.insert(UndoStack, table.clone(ActiveFlags))
	if #UndoStack > 60 then table.remove(UndoStack, 1) end
	table.clear(RedoStack)
end

local function rawApplyTable(flagTable, replaceExisting)
	local clean, skipped = sanitizeFlagTable(flagTable)
	if replaceExisting then ActiveFlags = {} end
	local count = 0
	for k, v in pairs(clean) do
		applySingleFFlag(k, v)
		count += 1
	end
	return count, skipped
end

local function commit(label, fn)
	pushUndo()
	local ok, err = pcall(fn)
	reconcileLiveVisuals()
	queueAutosave()
	requestRefresh()
	logEvent(label)
	if not ok then
		notify("Action Failed", tostring(err), "alert-triangle", 4)
	end
	return ok
end

local function undo()
	if #UndoStack == 0 then
		notify("Undo", "Nothing to undo.", "info", 3)
		return
	end
	table.insert(RedoStack, table.clone(ActiveFlags))
	ActiveFlags = table.remove(UndoStack)
	reconcileLiveVisuals()
	queueAutosave()
	requestRefresh()
	logEvent("Undo")
	notify("Undo", string.format("Restored previous state (%d undo / %d redo).", #UndoStack, #RedoStack), "undo-2", 3)
end

local function redo()
	if #RedoStack == 0 then
		notify("Redo", "Nothing to redo.", "info", 3)
		return
	end
	table.insert(UndoStack, table.clone(ActiveFlags))
	ActiveFlags = table.remove(RedoStack)
	reconcileLiveVisuals()
	queueAutosave()
	requestRefresh()
	logEvent("Redo")
	notify("Redo", string.format("Re-applied state (%d undo / %d redo).", #UndoStack, #RedoStack), "redo-2", 3)
end

local function setPotatoEnabled(state)
	commit("Potato Mode " .. (state and "ON" or "OFF"), function()
		ActiveFlags.BloxeyPotatoLive = state
		if state then
			rawApplyTable(Presets["Potato Mode (Extreme FPS)"], false)
		end
	end)
end

-- ============================================================
-- STARTUP LOADER
-- ============================================================
local function loadStartupSettings()
	if hasFileIO and isfile(AUTOLOAD_PATH) then
		local okName, profName = pcall(readfile, AUTOLOAD_PATH)
		if okName and profName then
			profName = trim(profName)
			if profName ~= "" then
				local profPath = string.format("%s/%s.json", PROFILES_FOLDER, profName)
				if isfile(profPath) then
					local okDec, dec = pcall(HttpService.JSONDecode, HttpService, readfile(profPath))
					if okDec and type(dec) == "table" then
						rawApplyTable(dec, true)
						reconcileLiveVisuals()
						logEvent("Auto-loaded profile: " .. profName)
						return
					end
				end
			end
		end
	end
	if hasFileIO and isfile(CLIENT_SETTINGS_PATH) then
		local okRead, content = pcall(readfile, CLIENT_SETTINGS_PATH)
		if okRead then
			local okDec, dec = pcall(HttpService.JSONDecode, HttpService, content)
			if okDec and type(dec) == "table" then
				rawApplyTable(dec, true)
				reconcileLiveVisuals()
				logEvent("Loaded ClientAppSettings.json")
			end
		end
	end
end
loadStartupSettings()

-- ============================================================
-- GLOBAL PERFORMANCE SAMPLER (feeds HUD, Governor, stats)
-- ============================================================
local Perf = { fps = 0, history = {}, samples = {}, frameCount = 0, elapsed = 0, startTime = os.clock() }
connect(RunService.RenderStepped, function(dt)
	Perf.frameCount += 1
	Perf.elapsed += dt
	if Perf.elapsed >= 0.5 then
		Perf.fps = math.round(Perf.frameCount / Perf.elapsed)
		table.insert(Perf.history, Perf.fps)
		if #Perf.history > 60 then table.remove(Perf.history, 1) end
		table.insert(Perf.samples, Perf.fps)
		if #Perf.samples > 1200 then table.remove(Perf.samples, 1) end
		Perf.frameCount = 0
		Perf.elapsed = 0
	end
end)

local function sessionStats()
	local n = #Perf.samples
	if n == 0 then return 0, 0, 0 end
	local sum = 0
	local copy = table.clone(Perf.samples)
	for _, v in ipairs(copy) do sum += v end
	table.sort(copy)
	local nLow = math.max(1, math.floor(n * 0.01))
	local lowSum = 0
	for i = 1, nLow do lowSum += copy[i] end
	return math.round(sum / n), math.round(lowSum / nLow), n
end

-- ============================================================
-- PERFORMANCE HUD v2 (draggable + sparkline + session stats)
-- ============================================================
local PerfHudGui = nil
local HudConns = {}

local function setPerfHud(enabled)
	for _, c in ipairs(HudConns) do pcall(function() c:Disconnect() end) end
	table.clear(HudConns)
	if PerfHudGui then PerfHudGui:Destroy() PerfHudGui = nil end
	if not enabled then return end

	local parentGui = nil
	pcall(function()
		parentGui = (type(gethui) == "function" and gethui()) or CoreGui
	end)
	if not parentGui and LocalPlayer then
		parentGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
	end
	if not parentGui then return end

	local gui = Instance.new("ScreenGui")
	gui.Name = "BloxeystrapPerfHUD"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.Parent = parentGui

	local frame = Instance.new("Frame")
	frame.Size = UDim2.new(0, 280, 0, 84)
	frame.Position = UDim2.new(0, 14, 0, 14)
	frame.BackgroundColor3 = Color3.fromRGB(18, 18, 22)
	frame.BackgroundTransparency = 0.15
	frame.BorderSizePixel = 0
	frame.Active = true
	frame.Parent = gui
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = frame

	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, -12, 0, 16)
	label.Position = UDim2.new(0, 6, 0, 4)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.Code
	label.TextSize = 13
	label.TextColor3 = Color3.fromRGB(235, 240, 255)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = "Bloxeystrap • ..."
	label.Parent = frame

	local label2 = Instance.new("TextLabel")
	label2.Size = UDim2.new(1, -12, 0, 14)
	label2.Position = UDim2.new(0, 6, 0, 20)
	label2.BackgroundTransparency = 1
	label2.Font = Enum.Font.Code
	label2.TextSize = 11
	label2.TextColor3 = Color3.fromRGB(160, 170, 190)
	label2.TextXAlignment = Enum.TextXAlignment.Left
	label2.Text = "avg -- • 1% low --"
	label2.Parent = frame

	local graph = Instance.new("Frame")
	graph.Size = UDim2.new(1, -12, 0, 30)
	graph.Position = UDim2.new(0, 6, 1, -36)
	graph.BackgroundTransparency = 1
	graph.Parent = frame

	local bars = {}
	for i = 1, 30 do
		local bar = Instance.new("Frame")
		bar.AnchorPoint = Vector2.new(0, 1)
		bar.Position = UDim2.new(0, (i - 1) * 9, 1, 0)
		bar.Size = UDim2.new(0, 7, 0, 2)
		bar.BackgroundColor3 = Color3.fromRGB(80, 200, 120)
		bar.BorderSizePixel = 0
		bar.Parent = graph
		bars[i] = bar
	end

	-- Dragging
	local dragging, dragStart, startPos = false, nil, nil
	table.insert(HudConns, connect(frame.InputBegan, function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = frame.Position
			local endConn
			endConn = input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					dragging = false
					if endConn then endConn:Disconnect() end
				end
			end)
		end
	end))
	table.insert(HudConns, connect(UserInputService.InputChanged, function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
			local delta = input.Position - dragStart
			frame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale, startPos.Y.Offset + delta.Y)
		end
	end))

	PerfHudGui = gui
	task.spawn(function()
		while PerfHudGui == gui and gui.Parent do
			task.wait(0.5)
			if PerfHudGui ~= gui then break end
			pcall(function()
				local avg, low1 = sessionStats()
				local mem = math.round(Stats:GetTotalMemoryUsageMb())
				label.Text = string.format("FPS %d | %dms | %dMB | %d Flags", Perf.fps, getLivePing(), mem, getFlagCount())
				label2.Text = string.format("avg %d • 1%% low %d • drag to move", avg, low1)
				local hist = Perf.history
				local offset = 30 - #hist
				for i = 1, 30 do
					local v = hist[i - offset]
					local bar = bars[i]
					if v then
						local h = math.clamp(v / 240, 0.05, 1) * 30
						bar.Size = UDim2.new(0, 7, 0, h)
						if v >= 100 then
							bar.BackgroundColor3 = Color3.fromRGB(80, 200, 120)
						elseif v >= 50 then
							bar.BackgroundColor3 = Color3.fromRGB(230, 190, 60)
						else
							bar.BackgroundColor3 = Color3.fromRGB(230, 80, 80)
						end
						bar.BackgroundTransparency = 0
					else
						bar.BackgroundTransparency = 0.8
						bar.Size = UDim2.new(0, 7, 0, 2)
					end
				end
			end)
		end
	end)
end
table.insert(Restorers, function() setPerfHud(false) end)

-- ============================================================
-- AUTO PERFORMANCE GOVERNOR (live tiers, hysteresis, JSON-safe)
-- ============================================================
local Governor = { enabled = false, tier = 0, low = 45, high = 75, lowTimer = 0, highTimer = 0 }

local function applyGovernorTier(t)
	reconcileLiveVisuals() -- baseline = user's flags
	if t >= 1 then
		for _, fx in ipairs(Lighting:GetChildren()) do
			if fx:IsA("PostEffect") then fx.Enabled = false end
		end
		Lighting.GlobalShadows = false
	end
	if t >= 2 then setLivePotatoMode(true) end
	if t >= 3 then setGraySkyLive(true) end
end

local function stopGovernor()
	if not Governor.enabled then return end
	Governor.enabled = false
	Governor.tier = 0
	Governor.lowTimer = 0
	Governor.highTimer = 0
	reconcileLiveVisuals()
	requestRefresh()
	logEvent("Governor stopped")
end

local function startGovernor()
	if Governor.enabled then return end
	Governor.enabled = true
	Governor.tier = 0
	Governor.lowTimer = 0
	Governor.highTimer = 0
	logEvent("Governor started")
	task.spawn(function()
		while Governor.enabled do
			task.wait(1)
			if not Governor.enabled then break end
			local fps = Perf.fps
			if fps > 0 then
				local effHigh = math.max(Governor.high, Governor.low + 5)
				if fps < Governor.low then
					Governor.lowTimer += 1
					Governor.highTimer = 0
				elseif fps > effHigh then
					Governor.highTimer += 1
					Governor.lowTimer = 0
				else
					Governor.lowTimer = 0
					Governor.highTimer = 0
				end
				if Governor.lowTimer >= 4 and Governor.tier < 3 then
					Governor.tier += 1
					Governor.lowTimer = 0
					applyGovernorTier(Governor.tier)
					notify("Governor", string.format("FPS low — escalated to tier %d (live only).", Governor.tier), "gauge", 3)
					logEvent("Governor tier -> " .. Governor.tier)
				elseif Governor.highTimer >= 10 and Governor.tier > 0 then
					Governor.tier -= 1
					Governor.highTimer = 0
					applyGovernorTier(Governor.tier)
					notify("Governor", string.format("FPS stable — relaxed to tier %d.", Governor.tier), "gauge", 3)
					logEvent("Governor tier -> " .. Governor.tier)
				elseif Governor.tier > 0 then
					applyGovernorTier(Governor.tier) -- re-assert overlay
				end
			end
			if GovernorParagraph then
				setDesc(GovernorParagraph, string.format(
					"Status: %s  |  Tier: %d/3\nTier 1: PostFX+Shadows off • Tier 2: +Potato • Tier 3: +Gray Sky\nLive visuals only — your JSON is never modified.",
					Governor.enabled and "RUNNING" or "STOPPED", Governor.tier))
			end
		end
		if GovernorParagraph then
			setDesc(GovernorParagraph, "Status: STOPPED  |  Tier: 0/3\nLive visuals only — your JSON is never modified.")
		end
	end)
end
table.insert(Restorers, function() stopGovernor() end)

-- ============================================================
-- BENCHMARK SUITE
-- ============================================================
local Bench = { running = false, abort = false, results = {} }

local function benchReportText()
	if #Bench.results == 0 then return "No benchmarks run yet." end
	local r = Bench.results[#Bench.results]
	return string.format(
		"Last run (%s UTC)\nDuration: %.1fs  |  Samples: %d\nAvg: %d FPS  |  Min: %d  |  Max: %d\n1%% low: %d FPS  |  Flags: %d  |  Potato: %s",
		r.when, r.duration, r.samples, r.avg, r.min, r.max, r.low1, r.flags, r.potato and "ON" or "OFF")
end

local function startBenchmark(duration)
	if Bench.running then
		notify("Benchmark", "Already running.", "info", 3)
		return
	end
	Bench.running = true
	Bench.abort = false
	local governorWasOn = Governor.enabled
	if governorWasOn then stopGovernor() end
	notify("Benchmark", string.format("Sampling for %ds — play normally.", duration), "timer", 3)
	logEvent("Benchmark started (" .. duration .. "s)")

	local dts = {}
	local conn = connect(RunService.RenderStepped, function(dt)
		if not Bench.abort then table.insert(dts, dt) end
	end)
	local t0 = os.clock()
	while os.clock() - t0 < duration and not Bench.abort do
		task.wait(0.1)
	end
	local elapsed = os.clock() - t0
	conn:Disconnect()
	Bench.running = false
	if governorWasOn then startGovernor() end

	if Bench.abort or #dts < 10 then
		notify("Benchmark", "Aborted — not enough samples.", "alert-triangle", 3)
		return
	end

	local fpsList = {}
	local sum, mn, mx = 0, math.huge, 0
	for _, dt in ipairs(dts) do
		if dt > 0 then
			local f = 1 / dt
			table.insert(fpsList, f)
			sum += f
			if f < mn then mn = f end
			if f > mx then mx = f end
		end
	end
	if #fpsList == 0 then return end
	local avg = sum / #fpsList
	table.sort(fpsList)
	local nLow = math.max(1, math.floor(#fpsList * 0.01))
	local lowSum = 0
	for i = 1, nLow do lowSum += fpsList[i] end

	local result = {
		when = os.date("!%Y-%m-%d %H:%M:%S"),
		place = game.PlaceId,
		duration = math.round(elapsed * 10) / 10,
		samples = #fpsList,
		avg = math.round(avg),
		min = math.round(mn),
		max = math.round(mx),
		low1 = math.round(lowSum / nLow),
		flags = getFlagCount(),
		potato = VisualCache.PotatoActive,
	}
	table.insert(Bench.results, result)
	if #Bench.results > 20 then table.remove(Bench.results, 1) end

	if hasFileIO then
		pcall(function()
			ensureFolders()
			local history = {}
			if isfile(BENCH_PATH) then
				local ok, dec = pcall(HttpService.JSONDecode, HttpService, readfile(BENCH_PATH))
				if ok and type(dec) == "table" then history = dec end
			end
			table.insert(history, result)
			while #history > 20 do table.remove(history, 1) end
			writefile(BENCH_PATH, HttpService:JSONEncode(history))
		end)
	end
	if BenchParagraph then setDesc(BenchParagraph, benchReportText()) end
	notify("Benchmark Complete", string.format("Avg %d FPS • 1%% low %d • Min %d", result.avg, result.low1, result.min), "check", 5)
	logEvent(string.format("Benchmark: avg %d, 1%% low %d", result.avg, result.low1))
end
table.insert(Restorers, function() Bench.abort = true end)

-- ============================================================
-- FREECAM
-- ============================================================
local Freecam = {
	enabled = false, key = Enum.KeyCode.F, speed = 60, sens = 3,
	yaw = 0, pitch = 0, pos = Vector3.zero, keys = {},
	conns = {}, bindName = "BloxeystrapFreecam",
	origType = nil, origSubject = nil, origFocus = nil, origBehavior = nil,
}

local function setControlsEnabled(enabled)
	pcall(function()
		local ps = LocalPlayer and LocalPlayer:FindFirstChild("PlayerScripts")
		local pm = ps and ps:FindFirstChild("PlayerModule")
		if pm then
			local controls = require(pm):GetControls()
			if enabled then controls:Enable() else controls:Disable() end
		end
	end)
end

local function setFreecam(enabled)
	if enabled == Freecam.enabled then return end
	local cam = Workspace.CurrentCamera
	if not cam then return end
	Freecam.enabled = enabled

	if enabled then
		Freecam.origType = cam.CameraType
		Freecam.origSubject = cam.CameraSubject
		Freecam.origFocus = cam.Focus
		Freecam.origBehavior = UserInputService.MouseBehavior
		Freecam.pos = cam.CFrame.Position
		local rx, ry = cam.CFrame:ToOrientation()
		Freecam.pitch = rx
		Freecam.yaw = ry
		Freecam.keys = {}
		cam.CameraType = Enum.CameraType.Scriptable
		setControlsEnabled(false)

		table.insert(Freecam.conns, connect(UserInputService.InputBegan, function(input, gpe)
			if gpe then return end
			if input.UserInputType == Enum.UserInputType.Keyboard then
				Freecam.keys[input.KeyCode] = true
			end
		end))
		table.insert(Freecam.conns, connect(UserInputService.InputEnded, function(input)
			if input.UserInputType == Enum.UserInputType.Keyboard then
				Freecam.keys[input.KeyCode] = nil
			end
		end))

		RunService:BindToRenderStep(Freecam.bindName, Enum.RenderPriority.Camera.Value + 1, function(dt)
			if not Freecam.enabled then return end
			cam = Workspace.CurrentCamera
			if not cam then return end
			local looking = UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
			if looking then
				UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
				local d = UserInputService:GetMouseDelta()
				local f = Freecam.sens * 0.002
				Freecam.yaw -= d.X * f
				Freecam.pitch = math.clamp(Freecam.pitch - d.Y * f, -1.5, 1.5)
			else
				UserInputService.MouseBehavior = Enum.MouseBehavior.Default
			end
			local rot = CFrame.Angles(0, Freecam.yaw, 0) * CFrame.Angles(Freecam.pitch, 0, 0)
			local move = Vector3.zero
			local k = Freecam.keys
			if k[Enum.KeyCode.W] then move += rot.LookVector end
			if k[Enum.KeyCode.S] then move -= rot.LookVector end
			if k[Enum.KeyCode.D] then move += rot.RightVector end
			if k[Enum.KeyCode.A] then move -= rot.RightVector end
			if k[Enum.KeyCode.Space] or k[Enum.KeyCode.E] then move += Vector3.yAxis end
			if k[Enum.KeyCode.LeftControl] or k[Enum.KeyCode.Q] then move -= Vector3.yAxis end
			if move.Magnitude > 0 then move = move.Unit end
			local spd = Freecam.speed
			if k[Enum.KeyCode.LeftShift] then spd *= 3 end
			Freecam.pos += move * spd * dt
			cam.CFrame = CFrame.new(Freecam.pos) * rot
			cam.Focus = CFrame.new(Freecam.pos + rot.LookVector * 20)
		end)
		logEvent("Freecam ON")
	else
		pcall(function() RunService:UnbindFromRenderStep(Freecam.bindName) end)
		for _, c in ipairs(Freecam.conns) do pcall(function() c:Disconnect() end) end
		table.clear(Freecam.conns)
		pcall(function() UserInputService.MouseBehavior = Freecam.origBehavior or Enum.MouseBehavior.Default end)
		pcall(function()
			cam = Workspace.CurrentCamera
			if cam then
				cam.CameraType = Freecam.origType or Enum.CameraType.Custom
				local subject = Freecam.origSubject
				if not subject or not subject.Parent then
					local char = LocalPlayer and LocalPlayer.Character
					subject = char and char:FindFirstChildOfClass("Humanoid")
				end
				if subject then cam.CameraSubject = subject end
			end
		end)
		setControlsEnabled(true)
		logEvent("Freecam OFF")
	end
end
table.insert(Restorers, function() setFreecam(false) end)

-- ============================================================
-- WORLD SOUND MUTE (reversible)
-- ============================================================
local SoundMute = { enabled = false, cache = {}, conns = {} }

local function muteOne(s)
	if SoundMute.cache[s] == nil then
		SoundMute.cache[s] = s.Volume
	end
	s.Volume = 0
end

local function setSoundMute(enabled)
	if enabled == SoundMute.enabled then return end
	SoundMute.enabled = enabled
	if enabled then
		for _, root in ipairs({ Workspace, SoundService }) do
			for _, d in ipairs(root:GetDescendants()) do
				if d:IsA("Sound") then pcall(muteOne, d) end
			end
			table.insert(SoundMute.conns, connect(root.DescendantAdded, function(d)
				if SoundMute.enabled and d:IsA("Sound") then pcall(muteOne, d) end
			end))
		end
		logEvent("Sound mute ON")
	else
		for _, c in ipairs(SoundMute.conns) do pcall(function() c:Disconnect() end) end
		table.clear(SoundMute.conns)
		for s, vol in pairs(SoundMute.cache) do
			if s and s.Parent then pcall(function() s.Volume = vol end) end
		end
		table.clear(SoundMute.cache)
		logEvent("Sound mute OFF")
	end
end
table.insert(Restorers, function() setSoundMute(false) end)

-- ============================================================
-- CAMERA & LIGHTING LOCKS
-- ============================================================
local targetFOV = 70
local fovLockConn = nil
local function setFovLock(state)
	if fovLockConn then fovLockConn:Disconnect() fovLockConn = nil end
	if state then
		fovLockConn = connect(RunService.RenderStepped, function()
			local cam = Workspace.CurrentCamera
			if cam and cam.FieldOfView ~= targetFOV then cam.FieldOfView = targetFOV end
		end)
	end
end
table.insert(Restorers, function() setFovLock(false) end)

local infZoomLoopConn, infZoomCharConn = nil, nil
local infZoomEnabled = false
local function enforceInfiniteZoom()
	if not LocalPlayer then return end
	pcall(function()
		LocalPlayer.CameraMaxZoomDistance = math.huge
		LocalPlayer.DevCameraOcclusionMode = Enum.DevCameraOcclusionMode.Invisicam
	end)
end
local function setInfiniteZoom(state)
	infZoomEnabled = state
	if infZoomLoopConn then infZoomLoopConn:Disconnect() infZoomLoopConn = nil end
	if infZoomCharConn then infZoomCharConn:Disconnect() infZoomCharConn = nil end
	if state and LocalPlayer then
		VisualCache.OrigMaxZoom = LocalPlayer.CameraMaxZoomDistance
		VisualCache.OrigOcclusionMode = LocalPlayer.DevCameraOcclusionMode
		enforceInfiniteZoom()
		infZoomLoopConn = connect(RunService.RenderStepped, function()
			if infZoomEnabled and LocalPlayer then
				if LocalPlayer.CameraMaxZoomDistance ~= math.huge then
					LocalPlayer.CameraMaxZoomDistance = math.huge
				end
				if LocalPlayer.DevCameraOcclusionMode ~= Enum.DevCameraOcclusionMode.Invisicam then
					LocalPlayer.DevCameraOcclusionMode = Enum.DevCameraOcclusionMode.Invisicam
				end
			end
		end)
		infZoomCharConn = connect(LocalPlayer.CharacterAdded, function()
			task.wait(0.2)
			if infZoomEnabled then enforceInfiniteZoom() end
		end)
	elseif LocalPlayer then
		pcall(function()
			LocalPlayer.CameraMaxZoomDistance = VisualCache.OrigMaxZoom or 128
			LocalPlayer.DevCameraOcclusionMode = VisualCache.OrigOcclusionMode or Enum.DevCameraOcclusionMode.Zoom
		end)
	end
end
table.insert(Restorers, function() setInfiniteZoom(false) end)

local shiftLockConn = nil
local function setShiftLock(state)
	if shiftLockConn then shiftLockConn:Disconnect() shiftLockConn = nil end
	if state and LocalPlayer then
		VisualCache.OrigMouseLock = LocalPlayer.DevEnableMouseLock
		LocalPlayer.DevEnableMouseLock = true
		shiftLockConn = connect(RunService.RenderStepped, function()
			if LocalPlayer and not LocalPlayer.DevEnableMouseLock then
				LocalPlayer.DevEnableMouseLock = true
			end
		end)
	elseif LocalPlayer then
		pcall(function() LocalPlayer.DevEnableMouseLock = VisualCache.OrigMouseLock end)
	end
end
table.insert(Restorers, function() setShiftLock(false) end)

local fullbrightConn = nil
local function setFullbright(state)
	if fullbrightConn then fullbrightConn:Disconnect() fullbrightConn = nil end
	if state then
		VisualCache.OrigFogEnd = Lighting.FogEnd
		VisualCache.OrigBrightness = Lighting.Brightness
		fullbrightConn = connect(RunService.RenderStepped, function()
			Lighting.FogEnd = 1e6
			Lighting.Brightness = 2.5
			Lighting.GlobalShadows = false
		end)
	else
		Lighting.FogEnd = VisualCache.OrigFogEnd
		Lighting.Brightness = VisualCache.OrigBrightness
		Lighting.GlobalShadows = VisualCache.OrigGlobalShadows
	end
end
table.insert(Restorers, function() setFullbright(false) end)

local lockedClockTime = Lighting.ClockTime
local timeLockConn = nil
local function setTimeLock(state)
	if timeLockConn then timeLockConn:Disconnect() timeLockConn = nil end
	if state then
		timeLockConn = connect(RunService.RenderStepped, function()
			if Lighting.ClockTime ~= lockedClockTime then Lighting.ClockTime = lockedClockTime end
		end)
	else
		Lighting.ClockTime = VisualCache.OrigClockTime
	end
end
table.insert(Restorers, function() setTimeLock(false) end)

local colorLockConn = nil
local lockColors = {
	Ambient = Lighting.Ambient,
	OutdoorAmbient = Lighting.OutdoorAmbient,
	FogColor = Lighting.FogColor,
}
local function setColorLock(state)
	if colorLockConn then colorLockConn:Disconnect() colorLockConn = nil end
	if state then
		colorLockConn = connect(RunService.RenderStepped, function()
			Lighting.Ambient = lockColors.Ambient
			Lighting.OutdoorAmbient = lockColors.OutdoorAmbient
			Lighting.FogColor = lockColors.FogColor
		end)
	else
		Lighting.Ambient = VisualCache.OrigAmbient
		Lighting.OutdoorAmbient = VisualCache.OrigOutdoorAmbient
		Lighting.FogColor = VisualCache.OrigFogColor
	end
end
table.insert(Restorers, function() setColorLock(false) end)

-- ============================================================
-- HOTKEYS (Freecam + Potato), configurable via dropdowns
-- ============================================================
local potatoKey = Enum.KeyCode.G
connect(UserInputService.InputBegan, function(input, gpe)
	if gpe then return end
	if input.UserInputType ~= Enum.UserInputType.Keyboard then return end
	if input.KeyCode == Freecam.key then
		setFreecam(not Freecam.enabled)
		isSyncingUI = true
		setToggle(UIControls.Freecam, Freecam.enabled)
		isSyncingUI = false
	elseif input.KeyCode == potatoKey then
		setPotatoEnabled(not VisualCache.PotatoActive)
		isSyncingUI = true
		setToggle(UIControls.PotatoLive, VisualCache.PotatoActive)
		isSyncingUI = false
	end
end)

-- ============================================================
-- SERVER TOOLS
-- ============================================================
local teleportQueueEnabled = false
local teleportQueueUrl = ""

local function doTeleport(fn)
	if teleportQueueEnabled and hasQueue and teleportQueueUrl ~= "" then
		pcall(queueFunc, string.format('loadstring(game:HttpGet(%q))()', teleportQueueUrl))
	end
	local ok, err = pcall(fn)
	if not ok then
		notify("Teleport Failed", tostring(err), "alert-triangle", 4)
	end
end

local Servers = { list = {}, byLabel = {}, fetching = false, selected = nil }

local function refreshServerDropdown()
	if not ServerDropdown then return end
	local labels = {}
	for _, s in ipairs(Servers.list) do table.insert(labels, s.label) end
	if #labels == 0 then labels = { "(none)" } end
	refreshDropdown(ServerDropdown, labels)
end

local function fetchServers()
	if Servers.fetching then return end
	Servers.fetching = true
	if ServerStatusParagraph then setDesc(ServerStatusParagraph, "Fetching server list...") end
	task.spawn(function()
		local entries, byLabel = {}, {}
		local cursor = ""
		local pages = 0
		repeat
			pages += 1
			local url = string.format("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100", game.PlaceId)
			if cursor ~= "" then url = url .. "&cursor=" .. HttpService:UrlEncode(cursor) end
			local ok, res = pcall(function() return HttpService:JSONDecode(game:HttpGet(url)) end)
			if not ok or type(res) ~= "table" or type(res.data) ~= "table" then break end
			for _, srv in ipairs(res.data) do
				if srv.id ~= game.JobId and type(srv.playing) == "number" then
					local label = string.format("%d/%d players • %dms • %s",
						srv.playing, srv.maxPlayers or 0, srv.ping or 0, tostring(srv.id):sub(1, 8))
					table.insert(entries, { id = srv.id, label = label, playing = srv.playing, max = srv.maxPlayers or 0 })
					byLabel[label] = srv.id
				end
			end
			cursor = res.nextPageCursor or ""
		until cursor == "" or pages >= 3
		Servers.list = entries
		Servers.byLabel = byLabel
		Servers.fetching = false
		refreshServerDropdown()
		if ServerStatusParagraph then
			setDesc(ServerStatusParagraph, string.format("%d servers found (up to 3 pages). Select one below and press Join.", #entries))
		end
		logEvent("Server list fetched: " .. #entries)
	end)
end

-- ============================================================
-- PROFILES (fixed path parsing + rename / clipboard / autoload)
-- ============================================================
local profileName = "competitive"
local selectedSavedProfile = "(none)"

local function getSavedProfiles()
	local list = {}
	if hasListFiles and hasFolders and isfolder(PROFILES_FOLDER) then
		for _, f in ipairs(listfiles(PROFILES_FOLDER)) do
			local name = f:match("([^/\\]+)%.json$") -- FIX: exclude both separators
			if name then table.insert(list, name) end
		end
	end
	table.sort(list)
	if #list == 0 then table.insert(list, "(none)") end
	return list
end

local function refreshProfileDropdown()
	if not ProfileDropdown then return end
	refreshDropdown(ProfileDropdown, getSavedProfiles())
end

-- ============================================================
-- DIAGNOSTICS
-- ============================================================
local function buildReport()
	local avg, low1 = sessionStats()
	local mem = 0
	pcall(function() mem = math.round(Stats:GetTotalMemoryUsageMb()) end)
	local lines = {
		"=== Bloxeystrap v4.0 Diagnostics ===",
		"Time (UTC): " .. os.date("!%Y-%m-%d %H:%M:%S"),
		"Executor: " .. executorName,
		string.format("Place: %d (v%d)  Job: %s", game.PlaceId, game.PlaceVersion, game.JobId),
		"Players: " .. #Players:GetPlayers(),
		string.format("Uptime: %ds  |  Session FPS avg %d / 1%% low %d", math.floor(os.clock() - Perf.startTime), avg, low1),
		string.format("Ping: %dms  |  Memory: %dMB  |  Flags: %d", getLivePing(), mem, getFlagCount()),
		"Potato: " .. (VisualCache.PotatoActive and "ON" or "OFF") .. "  |  Governor tier: " .. Governor.tier,
		"--- Capabilities ---",
		"setfflag: " .. tostring(hasSetFFlag) .. "  getfflag: " .. tostring(hasGetFFlag),
		"setfpscap: " .. tostring(hasSetFpsCap) .. "  clipboard: " .. tostring(hasClipboard) .. "/" .. tostring(hasGetClipboard),
		"fileIO: " .. tostring(hasFileIO) .. "  folders: " .. tostring(hasFolders) .. "  listfiles: " .. tostring(hasListFiles),
		"teleport queue: " .. tostring(hasQueue),
		"--- Recent activity ---",
	}
	local startIdx = math.max(1, #ActivityLog - 14)
	for i = startIdx, #ActivityLog do table.insert(lines, ActivityLog[i]) end
	return table.concat(lines, "\n")
end

-- ============================================================
-- PANIC RESTORE & UNLOAD
-- ============================================================
local function panicReset()
	for _, restore in ipairs(Restorers) do pcall(restore) end
	isSyncingUI = true
	for _, el in ipairs(FeatureToggles) do setToggle(el, false) end
	isSyncingUI = false
	ActiveFlags = {}
	reconcileLiveVisuals()
	if hasSetFpsCap then pcall(setfpscap, 0) end
	saveClientAppSettings()
	requestRefresh()
	logEvent("PANIC RESTORE")
	notify("Panic Restore", "All features disabled, visuals restored, flags cleared, FPS unlocked.", "shield", 5)
end

local function unloadBloxeystrap()
	panicReset()
	uiReady = false
	notify("Unloading", "Bloxeystrap is shutting down...", "power", 3)
	task.wait(0.3)
	for _, c in ipairs(AllConnections) do pcall(function() c:Disconnect() end) end
	table.clear(AllConnections)
	pcall(function() RunService:UnbindFromRenderStep(Freecam.bindName) end)
	setPerfHud(false)
	if not callMethod(Window, { "Destroy", "Close" }) then
		pcall(function()
			local parent = (type(gethui) == "function" and gethui()) or CoreGui
			for _, v in ipairs(parent:GetChildren()) do
				if v:IsA("ScreenGui") and v.Name:find("WindUI") then v:Destroy() end
			end
		end)
	end
	logEvent("Unloaded")
end

-- ============================================================
-- WINDOW & SIDEBAR
-- ============================================================
Window = WindUI:CreateWindow({
	Title = "Bloxeystrap",
	Icon = "zap",
	Author = "v4.0 • FastFlag & JSON Strap",
	Folder = "Bloxeystrap",
	Theme = "Dark",
})

local function sidebarSection(title)
	pcall(function() Window:Section({ Title = title }) end)
end

pcall(function()
	Window:CreateTopbarButton("theme-toggle", "moon", function()
		local current = "Dark"
		pcall(function() current = WindUI:GetCurrentTheme() end)
		pcall(function() WindUI:SetTheme(current == "Dark" and "Light" or "Dark") end)
	end, 990)
end)
pcall(function()
	Window:CreateTopbarButton("bloxey-panic", "shield", panicReset, 980)
end)

sidebarSection("Overview")
local HomeTab = Window:Tab({ Title = "Dashboard", Icon = "layout-dashboard", Desc = "Telemetry, HUD & quick presets" })
sidebarSection("FastFlags & Engine")
local GraphicsTab = Window:Tab({ Title = "Graphics & Potato", Icon = "monitor", Desc = "FPS, Potato Mode & visual FastFlags" })
local NetworkTab = Window:Tab({ Title = "Engine & Custom", Icon = "cpu", Desc = "Catalog, undo/redo, custom flags & browser" })
local JsonTab = Window:Tab({ Title = "JSON & Profiles", Icon = "braces", Desc = "Live Code viewer & profile manager" })
sidebarSection("Client & World")
local WorldTab = Window:Tab({ Title = "Camera & Lighting", Icon = "video", Desc = "Freecam, zoom, FOV, lighting & audio" })
local UtilitiesTab = Window:Tab({ Title = "Server & Mods", Icon = "server", Desc = "Server browser, anti-AFK & reconnect" })
sidebarSection("Automation")
local PerfTab = Window:Tab({ Title = "Performance", Icon = "activity", Desc = "Auto Governor & benchmark suite" })
sidebarSection("Configuration")
local SettingsTab = Window:Tab({ Title = "Settings", Icon = "settings", Desc = "Theme, config & unload" })
local DiagTab = Window:Tab({ Title = "Diagnostics", Icon = "file-text", Desc = "Executor report & activity log" })

-- ============================================================
-- TAB 1: DASHBOARD
-- ============================================================
HomeTab:Section({ Title = "Live System & Strap Diagnostics" })
StatusParagraph = HomeTab:Paragraph({ Title = "Bloxeystrap v4.0", Desc = "Initializing..." })

local hudToggle = HomeTab:Toggle({
	Title = "Performance HUD Overlay",
	Desc = "Draggable FPS sparkline + ping, memory, flag count & session stats",
	Value = false,
	Flag = "PerfHUD",
	Callback = function(state)
		if isSyncingUI then return end
		setPerfHud(state)
	end,
})
table.insert(FeatureToggles, hudToggle)

HomeTab:Button({ Title = "Refresh Telemetry", Icon = "refresh-cw", Callback = function() if refreshStatus then refreshStatus() end end })

HomeTab:Section({ Title = "Quick Strap Presets" })
local selectedPreset = "Max FPS (Esports)"
local presetReplaceMode = true
HomeTab:Dropdown({
	Title = "Preset Profile",
	Values = PresetOrder,
	Value = "Max FPS (Esports)",
	Callback = function(choice) selectedPreset = choice end,
})
HomeTab:Toggle({
	Title = "Replace Existing Flags on Apply",
	Desc = "Clears old flags before applying the selected preset",
	Value = true,
	Callback = function(state) presetReplaceMode = state end,
})
HomeTab:Button({
	Title = "Apply Selected Preset",
	Desc = "Applies FastFlags, syncs UI, updates live visuals (autosaves JSON)",
	Icon = "play",
	Callback = function()
		local presetData = Presets[selectedPreset]
		if not presetData then return end
		local count = 0
		commit("Preset: " .. selectedPreset, function()
			count = rawApplyTable(presetData, presetReplaceMode)
		end)
		notify("Preset Applied", string.format("'%s' active (%d flags). Undo available.", selectedPreset, count), "check", 4)
	end,
})
HomeTab:Button({
	Title = "Reset All Flags & Restore Visuals",
	Desc = "Clears flags, restores every cached visual, unlocks FPS (undoable)",
	Icon = "rotate-ccw",
	Callback = function()
		commit("Reset all flags", function() ActiveFlags = {} end)
		notify("Reset Complete", "Flags cleared and visuals restored. Undo available.", "check", 3)
	end,
})
HomeTab:Button({
	Title = "PANIC: Restore Everything",
	Desc = "Disables ALL features, restores all visuals, clears flags & unlocks FPS",
	Icon = "shield",
	Callback = panicReset,
})

-- ============================================================
-- TAB 2: GRAPHICS & POTATO
-- ============================================================
GraphicsTab:Section({ Title = "Live Potato Mode Engine" })
UIControls.PotatoLive = GraphicsTab:Toggle({
	Title = "Enable Live Potato Mode",
	Desc = "Strips textures, meshes, decals, particles, grass, water & shadows (reversible)",
	Value = VisualCache.PotatoActive,
	Flag = "PotatoLive",
	Callback = function(state)
		if isSyncingUI then return end
		setPotatoEnabled(state)
	end,
})
table.insert(FeatureToggles, UIControls.PotatoLive)

local hotkeyValues = { "F", "G", "H", "J", "K", "L", "B", "N", "M", "P", "V", "X", "Z", "C" }
GraphicsTab:Dropdown({
	Title = "Potato Mode Hotkey",
	Values = hotkeyValues,
	Value = "G",
	Callback = function(choice)
		potatoKey = Enum.KeyCode[choice] or Enum.KeyCode.G
	end,
})

GraphicsTab:Section({ Title = "Frame Rate & Renderer" })
UIControls.TargetFps = GraphicsTab:Slider({
	Title = "Target FPS Cap (DFIntTaskSchedulerTargetFps)",
	Step = 1,
	Value = { Min = 30, Max = 360, Default = tonumber(ActiveFlags.DFIntTaskSchedulerTargetFps) or 144 },
	Callback = function(val)
		if isSyncingUI then return end
		commit("FPS cap = " .. tostring(val), function()
			applySingleFFlag("DFIntTaskSchedulerTargetFps", val)
		end)
	end,
})
GraphicsTab:Dropdown({
	Title = "Preferred Graphics API (needs rejoin)",
	Values = { "Default", "Direct3D 11", "Direct3D 10", "Vulkan", "OpenGL" },
	Value = "Default",
	Callback = function(api)
		commit("Graphics API: " .. api, function()
			rawApplyTable({
				FFlagDebugGraphicsPreferD3D11 = (api == "Direct3D 11"),
				FFlagDebugGraphicsPreferD3D11FL10 = (api == "Direct3D 10"),
				FFlagDebugGraphicsPreferVulkan = (api == "Vulkan"),
				FFlagDebugGraphicsPreferOpenGL = (api == "OpenGL"),
			}, false)
		end)
	end,
})

GraphicsTab:Section({ Title = "Granular Visual FastFlags" })
UIControls.DisablePostFx = GraphicsTab:Toggle({
	Title = "Disable PostFX (FFlagDisablePostFx)",
	Desc = "Turns off Bloom, Blur, SunRays & ColorCorrection live",
	Value = toBool(ActiveFlags.FFlagDisablePostFx),
	Flag = "DisablePostFx",
	Callback = function(state)
		if isSyncingUI then return end
		commit("PostFX " .. (state and "off" or "on"), function()
			applySingleFFlag("FFlagDisablePostFx", state)
		end)
	end,
})
table.insert(FeatureToggles, UIControls.DisablePostFx)

UIControls.TextureQuality = GraphicsTab:Slider({
	Title = "Texture Quality Override (0 = Lowest, 3 = Max)",
	Step = 1,
	Value = { Min = 0, Max = 3, Default = tonumber(ActiveFlags.DFIntTextureQualityOverride) or 2 },
	Callback = function(val)
		if isSyncingUI then return end
		commit("Texture quality = " .. tostring(val), function()
			applySingleFFlag("DFIntTextureQualityOverride", val)
		end)
	end,
})
UIControls.DisableShadows = GraphicsTab:Toggle({
	Title = "Disable Global Shadows (FIntRenderShadowIntensity = 0)",
	Value = tonumber(ActiveFlags.FIntRenderShadowIntensity) == 0,
	Flag = "DisableShadows",
	Callback = function(state)
		if isSyncingUI then return end
		commit("Shadows " .. (state and "off" or "on"), function()
			applySingleFFlag("FIntRenderShadowIntensity", state and 0 or 1)
		end)
	end,
})
table.insert(FeatureToggles, UIControls.DisableShadows)

UIControls.DisableGrass = GraphicsTab:Toggle({
	Title = "Disable 3D Terrain Grass",
	Value = tonumber(ActiveFlags.FIntFRMMaxGrassDistance) == 0,
	Flag = "DisableGrass",
	Callback = function(state)
		if isSyncingUI then return end
		commit("Grass " .. (state and "off" or "on"), function()
			applySingleFFlag("FIntFRMMinGrassDistance", state and 0 or 50)
			applySingleFFlag("FIntFRMMaxGrassDistance", state and 0 or 150)
		end)
	end,
})
table.insert(FeatureToggles, UIControls.DisableGrass)

UIControls.GraySky = GraphicsTab:Toggle({
	Title = "Gray Skybox (FFlagDebugSkyGray)",
	Value = toBool(ActiveFlags.FFlagDebugSkyGray),
	Flag = "GraySky",
	Callback = function(state)
		if isSyncingUI then return end
		commit("Gray sky " .. (state and "on" or "off"), function()
			applySingleFFlag("FFlagDebugSkyGray", state)
		end)
	end,
})
table.insert(FeatureToggles, UIControls.GraySky)

-- ============================================================
-- TAB 3: ENGINE & CUSTOM FLAGS
-- ============================================================
NetworkTab:Section({ Title = "History" })
NetworkTab:Button({ Title = "Undo Last Flag Change", Icon = "undo-2", Callback = undo })
NetworkTab:Button({ Title = "Redo", Icon = "redo-2", Callback = redo })

NetworkTab:Section({ Title = "Engine & Telemetry Flags" })
UIControls.FrameBuffer = NetworkTab:Slider({
	Title = "Max Frame Buffer Size (DFIntMaxFrameBufferSize)",
	Step = 1,
	Value = { Min = 1, Max = 10, Default = tonumber(ActiveFlags.DFIntMaxFrameBufferSize) or 4 },
	Callback = function(val)
		if isSyncingUI then return end
		commit("Frame buffer = " .. tostring(val), function()
			applySingleFFlag("DFIntMaxFrameBufferSize", val)
		end)
	end,
})
UIControls.DisableTelemetry = NetworkTab:Toggle({
	Title = "Disable Client Telemetry",
	Desc = "Disables V2 counter, event, and stat telemetry flags",
	Value = toBool(ActiveFlags.FFlagDebugDisableTelemetryV2Event),
	Flag = "DisableTelemetry",
	Callback = function(state)
		if isSyncingUI then return end
		commit("Telemetry " .. (state and "off" or "on"), function()
			applySingleFFlag("FFlagDebugDisableTelemetryV2Counter", state)
			applySingleFFlag("FFlagDebugDisableTelemetryV2Event", state)
			applySingleFFlag("FFlagDebugDisableTelemetryV2Stat", state)
		end)
	end,
})
table.insert(FeatureToggles, UIControls.DisableTelemetry)

NetworkTab:Section({ Title = "FastFlag Catalog (searchable)" })
local catalogQuery = ""
local catalogSelected = Catalog[1].name

local function refreshCatalog()
	if not CatalogDropdown then return end
	local matches = {}
	local q = catalogQuery:lower()
	for _, entry in ipairs(Catalog) do
		if q == "" or entry.name:lower():find(q, 1, true) or entry.desc:lower():find(q, 1, true) then
			table.insert(matches, entry.name)
		end
		if #matches >= 40 then break end
	end
	if #matches == 0 then matches = { "(no matches)" } end
	refreshDropdown(CatalogDropdown, matches)
end

local function updateCatalogDesc()
	if not CatalogDesc then return end
	for _, entry in ipairs(Catalog) do
		if entry.name == catalogSelected then
			setDesc(CatalogDesc, string.format("%s\nType: %s  •  Safe default: %s", entry.desc, entry.kind, formatFlagValue(entry.default)))
			return
		end
	end
	setDesc(CatalogDesc, "Select a flag from the dropdown.")
end

NetworkTab:Input({
	Title = "Search Catalog",
	Placeholder = "e.g. shadow, texture, fps...",
	Callback = function(txt)
		catalogQuery = txt or ""
		refreshCatalog()
	end,
})
CatalogDropdown = NetworkTab:Dropdown({
	Title = "Matching Flags",
	Values = (function()
		local t = {}
		for _, e in ipairs(Catalog) do table.insert(t, e.name) end
		return t
	end)(),
	Value = Catalog[1].name,
	Callback = function(choice)
		catalogSelected = choice
		updateCatalogDesc()
	end,
})
CatalogDesc = NetworkTab:Paragraph({ Title = "Flag Info", Desc = "Select a flag from the dropdown." })
updateCatalogDesc()
NetworkTab:Button({
	Title = "Apply Catalog Flag (safe default)",
	Icon = "book-open",
	Callback = function()
		for _, entry in ipairs(Catalog) do
			if entry.name == catalogSelected then
				commit("Catalog: " .. entry.name, function()
					applySingleFFlag(entry.name, entry.default)
				end)
				notify("Flag Applied", entry.name .. " = " .. formatFlagValue(entry.default), "check", 3)
				return
			end
		end
		notify("Catalog", "Select a valid flag first.", "info", 3)
	end,
})

NetworkTab:Section({ Title = "Custom FastFlag Builder & Inspector" })
local customFlagName = ""
local customFlagValue = ""
NetworkTab:Input({
	Title = "FastFlag Name",
	Placeholder = "e.g. DFIntTaskSchedulerTargetFps",
	Callback = function(txt) customFlagName = trim(txt or "") end,
})
NetworkTab:Input({
	Title = "FastFlag Value",
	Placeholder = "e.g. 240, True, False, or string",
	Callback = function(txt) customFlagValue = txt or "" end,
})
NetworkTab:Button({
	Title = "Apply Custom Flag",
	Icon = "plus",
	Callback = function()
		if customFlagName == "" or not customFlagName:match("^[%a_][%w_]*$") then
			notify("Error", "Enter a valid FastFlag name (letters/numbers/underscores).", "alert-triangle", 3)
			return
		end
		local parsed = customFlagValue
		if customFlagValue:lower() == "true" then parsed = true
		elseif customFlagValue:lower() == "false" then parsed = false
		elseif tonumber(customFlagValue) ~= nil then parsed = tonumber(customFlagValue) end
		commit("Custom: " .. customFlagName, function()
			applySingleFFlag(customFlagName, parsed)
		end)
		notify("Flag Applied", customFlagName .. " = " .. tostring(parsed), "check", 3)
	end,
})
NetworkTab:Button({
	Title = "Remove Custom Flag",
	Icon = "trash-2",
	Callback = function()
		if customFlagName == "" or ActiveFlags[customFlagName] == nil then
			notify("Not Found", "Flag is not in ActiveFlags.", "info", 3)
			return
		end
		commit("Remove: " .. customFlagName, function()
			ActiveFlags[customFlagName] = nil
		end)
		notify("Flag Removed", "Removed " .. customFlagName .. " (undoable).", "check", 3)
	end,
})

local function inspectFlag(flagName)
	if not hasGetFFlag then
		notify("Unavailable", "getfflag() not supported by your executor.", "info", 3)
		return
	end
	local ok, val = pcall(getfflag, stripFlagPrefix(flagName))
	if not ok then ok, val = pcall(getfflag, flagName) end
	notify("FFlag Inspector", ok and string.format("%s = %s", flagName, tostring(val)) or "Flag not found in engine.", "search", 4)
end

NetworkTab:Button({
	Title = "Inspect Live Engine Value (getfflag)",
	Icon = "search",
	Callback = function()
		if customFlagName == "" then
			notify("Error", "Enter a FastFlag name first.", "info", 3)
			return
		end
		inspectFlag(customFlagName)
	end,
})

NetworkTab:Section({ Title = "Active Flag Browser" })
local function refreshFlagBrowser()
	if not FlagBrowserDropdown then return end
	local keys = {}
	for k in pairs(ActiveFlags) do table.insert(keys, k) end
	table.sort(keys)
	if #keys == 0 then keys = { "(none)" } end
	refreshDropdown(FlagBrowserDropdown, keys)
	if ActiveFlags[selectedFlagKey] == nil then
		selectedFlagKey = keys[1]
	end
end
FlagBrowserDropdown = NetworkTab:Dropdown({
	Title = "Active Flags",
	Values = { "(none)" },
	Value = "(none)",
	Callback = function(choice) selectedFlagKey = choice end,
})
NetworkTab:Button({
	Title = "Remove Selected Flag",
	Icon = "trash-2",
	Callback = function()
		if selectedFlagKey == "(none)" or ActiveFlags[selectedFlagKey] == nil then
			notify("Browser", "Select a valid flag.", "info", 3)
			return
		end
		local name = selectedFlagKey
		commit("Remove: " .. name, function() ActiveFlags[name] = nil end)
		notify("Removed", name .. " removed (undoable).", "check", 3)
	end,
})
NetworkTab:Button({
	Title = "Inspect Selected Flag",
	Icon = "search",
	Callback = function()
		if selectedFlagKey ~= "(none)" then inspectFlag(selectedFlagKey) end
	end,
})
NetworkTab:Button({
	Title = "Copy Selected Flag",
	Icon = "copy",
	Callback = function()
		local v = ActiveFlags[selectedFlagKey]
		if v == nil then return end
		local text = selectedFlagKey .. " = " .. formatFlagValue(v)
		if hasClipboard then
			setclipboard(text)
			notify("Copied", text, "copy", 3)
		else
			print("[Bloxeystrap]", text)
		end
	end,
})

-- ============================================================
-- TAB 4: JSON & PROFILES
-- ============================================================
JsonTab:Section({ Title = "Live ClientAppSettings.json" })
local okCode, codeEl = pcall(function()
	return JsonTab:Code({ Title = "ClientAppSettings.json (Read-Only)", Code = encodePrettyJSON(ActiveFlags) })
end)
if okCode and codeEl then
	UIControls.JsonViewer = codeEl
else
	UIControls.JsonViewer = JsonTab:Paragraph({ Title = "ClientAppSettings.json", Desc = encodePrettyJSON(ActiveFlags) })
end

local jsonReplaceMode = false
JsonTab:Toggle({
	Title = "Replace Active Flags on File Import",
	Desc = "OFF = Merge into current flags | ON = Replace all flags",
	Value = false,
	Callback = function(state) jsonReplaceMode = state end,
})
JsonTab:Button({
	Title = "Import from Bloxeystrap/import.json",
	Desc = "Reads JSON directly from file (values are sanitized & normalized)",
	Icon = "download",
	Callback = function()
		if not hasFileIO then
			notify("Unavailable", "readfile() not supported.", "info", 3)
			return
		end
		ensureFolders()
		if not isfile(IMPORT_JSON_PATH) then
			writefile(IMPORT_JSON_PATH, '{\n  "DFIntTaskSchedulerTargetFps": 240,\n  "FFlagDisablePostFx": true\n}')
			notify("Created import.json", "Edit " .. IMPORT_JSON_PATH .. " then click Import again.", "info", 5)
			return
		end
		local okRead, content = pcall(readfile, IMPORT_JSON_PATH)
		if not okRead then notify("Read Error", tostring(content), "alert-triangle", 4) return end
		local okDecode, decoded = pcall(HttpService.JSONDecode, HttpService, content)
		if not okDecode or type(decoded) ~= "table" then
			notify("JSON Error", "Invalid JSON in " .. IMPORT_JSON_PATH, "alert-triangle", 4)
			return
		end
		local count, skipped = 0, 0
		commit("Import JSON file", function()
			count, skipped = rawApplyTable(decoded, jsonReplaceMode)
		end)
		notify("JSON Applied", string.format("Applied %d flags (%d skipped). Undo available.", count, skipped), "check", 4)
	end,
})
JsonTab:Button({
	Title = "Save to ClientAppSettings.json",
	Icon = "save",
	Callback = function()
		local ok, info = saveClientAppSettings()
		notify(ok and "Saved JSON" or "Save Failed", ok and ("Saved to " .. info .. " (previous kept as .bak)") or info, ok and "check" or "alert-triangle", 4)
	end,
})
JsonTab:Button({
	Title = "Copy Formatted JSON to Clipboard",
	Icon = "copy",
	Callback = function()
		local jsonStr = encodePrettyJSON(ActiveFlags)
		if hasClipboard then
			setclipboard(jsonStr)
			notify("Copied", "ClientAppSettings.json copied.", "copy", 3)
		else
			print("[Bloxeystrap JSON]\n" .. jsonStr)
			notify("Console Output", "Printed JSON to F9 console.", "info", 4)
		end
	end,
})

JsonTab:Section({ Title = "Saved Profiles Manager" })
selectedSavedProfile = getSavedProfiles()[1]
JsonTab:Input({
	Title = "Profile Name (save / rename target)",
	Placeholder = "competitive",
	Callback = function(txt)
		local t = trim(txt or "")
		if t ~= "" then profileName = t:gsub("[/\\:%*%?\"<>|]", "_") end
	end,
})
ProfileDropdown = JsonTab:Dropdown({
	Title = "Select Saved Profile",
	Values = getSavedProfiles(),
	Value = selectedSavedProfile,
	Callback = function(choice) selectedSavedProfile = choice end,
})
JsonTab:Button({
	Title = "Save Current Flags as Profile",
	Icon = "folder-plus",
	Callback = function()
		if not hasFileIO then
			notify("Unavailable", "writefile() not supported.", "info", 3)
			return
		end
		ensureFolders()
		local path = string.format("%s/%s.json", PROFILES_FOLDER, profileName)
		writefile(path, encodePrettyJSON(ActiveFlags))
		refreshProfileDropdown()
		notify("Profile Saved", path, "check", 3)
		logEvent("Profile saved: " .. profileName)
	end,
})
JsonTab:Button({
	Title = "Load Selected Profile",
	Icon = "folder-open",
	Callback = function()
		if not hasFileIO or selectedSavedProfile == "(none)" then
			notify("No Profile", "Select a valid saved profile.", "info", 3)
			return
		end
		local path = string.format("%s/%s.json", PROFILES_FOLDER, selectedSavedProfile)
		if not isfile(path) then
			notify("Not Found", "Profile missing: " .. selectedSavedProfile, "alert-triangle", 3)
			return
		end
		local ok, decoded = pcall(HttpService.JSONDecode, HttpService, readfile(path))
		if ok and type(decoded) == "table" then
			local count = 0
			commit("Load profile: " .. selectedSavedProfile, function()
				count = rawApplyTable(decoded, true)
			end)
			notify("Profile Loaded", string.format("Loaded %d flags (undoable).", count), "check", 3)
		else
			notify("JSON Error", "Profile is corrupt: " .. selectedSavedProfile, "alert-triangle", 4)
		end
	end,
})
JsonTab:Button({
	Title = "Rename Selected Profile",
	Desc = "Renames to the name typed in the input above",
	Icon = "pencil",
	Callback = function()
		if not hasFileIO or not hasDelFile or selectedSavedProfile == "(none)" then
			notify("Unavailable", "Cannot rename (missing file APIs or profile).", "info", 3)
			return
		end
		local oldPath = string.format("%s/%s.json", PROFILES_FOLDER, selectedSavedProfile)
		local newPath = string.format("%s/%s.json", PROFILES_FOLDER, profileName)
		if not isfile(oldPath) or isfile(newPath) then
			notify("Rename Failed", "Source missing or target name already exists.", "alert-triangle", 3)
			return
		end
		local ok = pcall(function()
			writefile(newPath, readfile(oldPath))
			delfile(oldPath)
		end)
		if ok then
			selectedSavedProfile = profileName
			refreshProfileDropdown()
			notify("Renamed", selectedSavedProfile, "check", 3)
		end
	end,
})
JsonTab:Button({
	Title = "Export Selected Profile to Clipboard",
	Icon = "clipboard",
	Callback = function()
		if not hasFileIO or not hasClipboard or selectedSavedProfile == "(none)" then
			notify("Unavailable", "Needs file I/O + clipboard + a selected profile.", "info", 3)
			return
		end
		local path = string.format("%s/%s.json", PROFILES_FOLDER, selectedSavedProfile)
		if isfile(path) then
			setclipboard(readfile(path))
			notify("Exported", "Profile JSON copied to clipboard.", "copy", 3)
		end
	end,
})
JsonTab:Button({
	Title = "Import Profile from Clipboard",
	Desc = "Saves clipboard JSON as a new profile using the name above",
	Icon = "clipboard",
	Callback = function()
		if not hasFileIO or not hasGetClipboard then
			notify("Unavailable", "Needs file I/O + getclipboard().", "info", 3)
			return
		end
		local okClip, content = pcall(getclipboard)
		if not okClip or type(content) ~= "string" then
			notify("Clipboard Error", "Could not read clipboard.", "alert-triangle", 3)
			return
		end
		local okDec, dec = pcall(HttpService.JSONDecode, HttpService, content)
		if not okDec or type(dec) ~= "table" then
			notify("JSON Error", "Clipboard does not contain a valid flag JSON.", "alert-triangle", 4)
			return
		end
		local clean, skipped = sanitizeFlagTable(dec)
		ensureFolders()
		writefile(string.format("%s/%s.json", PROFILES_FOLDER, profileName), encodePrettyJSON(clean))
		refreshProfileDropdown()
		notify("Profile Imported", string.format("Saved '%s' (%d skipped).", profileName, skipped), "check", 4)
	end,
})
JsonTab:Button({
	Title = "Set Selected Profile as Auto-Load",
	Desc = "Automatically loads this profile whenever Bloxeystrap starts",
	Icon = "star",
	Callback = function()
		if not hasFileIO or selectedSavedProfile == "(none)" then return end
		writefile(AUTOLOAD_PATH, selectedSavedProfile)
		notify("Auto-Load Set", selectedSavedProfile .. " will load on startup.", "check", 3)
	end,
})
JsonTab:Button({
	Title = "Clear Auto-Load",
	Icon = "x",
	Callback = function()
		if not hasFileIO then return end
		pcall(function()
			if hasDelFile and isfile(AUTOLOAD_PATH) then delfile(AUTOLOAD_PATH) else writefile(AUTOLOAD_PATH, "") end
		end)
		notify("Auto-Load Cleared", "Falls back to ClientAppSettings.json on startup.", "check", 3)
	end,
})
JsonTab:Button({
	Title = "Delete Selected Profile",
	Icon = "trash-2",
	Callback = function()
		if not hasDelFile or selectedSavedProfile == "(none)" then
			notify("Unavailable", "Cannot delete profile.", "info", 3)
			return
		end
		local path = string.format("%s/%s.json", PROFILES_FOLDER, selectedSavedProfile)
		if isfile(path) then
			delfile(path)
			refreshProfileDropdown()
			notify("Deleted", "Deleted " .. selectedSavedProfile, "check", 3)
		end
	end,
})

-- ============================================================
-- TAB 5: CAMERA, LIGHTING & AUDIO
-- ============================================================
WorldTab:Section({ Title = "Freecam" })
UIControls.Freecam = WorldTab:Toggle({
	Title = "Enable Freecam",
	Desc = "WASD move • Space/E up • Ctrl/Q down • Shift = fast • Hold RMB to look",
	Value = false,
	Flag = "Freecam",
	Callback = function(state)
		if isSyncingUI then return end
		setFreecam(state)
	end,
})
table.insert(FeatureToggles, UIControls.Freecam)
WorldTab:Dropdown({
	Title = "Freecam Hotkey",
	Values = hotkeyValues,
	Value = "F",
	Callback = function(choice) Freecam.key = Enum.KeyCode[choice] or Enum.KeyCode.F end,
})
WorldTab:Slider({
	Title = "Freecam Speed (studs/s)",
	Step = 5,
	Value = { Min = 10, Max = 300, Default = 60 },
	Callback = function(val) Freecam.speed = val end,
})
WorldTab:Slider({
	Title = "Freecam Look Sensitivity",
	Step = 1,
	Value = { Min = 1, Max = 10, Default = 3 },
	Callback = function(val) Freecam.sens = val end,
})

WorldTab:Section({ Title = "Camera Enhancements" })
WorldTab:Slider({
	Title = "Field of View (FOV)",
	Step = 1,
	Value = { Min = 40, Max = 120, Default = 70 },
	Callback = function(val)
		targetFOV = val
		if Workspace.CurrentCamera then Workspace.CurrentCamera.FieldOfView = val end
	end,
})
local lockFovToggle = WorldTab:Toggle({
	Title = "Lock Custom FOV",
	Desc = "Prevents games from resetting your Field of View",
	Value = false,
	Flag = "LockFOV",
	Callback = function(state)
		if isSyncingUI then return end
		setFovLock(state)
	end,
})
table.insert(FeatureToggles, lockFovToggle)

local infZoomToggle = WorldTab:Toggle({
	Title = "Infinite Zoom & Invisicam",
	Desc = "Enforces math.huge zoom distance every frame & on respawn",
	Value = false,
	Flag = "InfiniteZoom",
	Callback = function(state)
		if isSyncingUI then return end
		setInfiniteZoom(state)
	end,
})
table.insert(FeatureToggles, infZoomToggle)

local shiftLockToggle = WorldTab:Toggle({
	Title = "Force Enable Shift-Lock",
	Desc = "Unlocks Shift-Lock in games that disable DevEnableMouseLock",
	Value = false,
	Flag = "ForceShiftLock",
	Callback = function(state)
		if isSyncingUI then return end
		setShiftLock(state)
	end,
})
table.insert(FeatureToggles, shiftLockToggle)

WorldTab:Section({ Title = "World Lighting & Audio" })
local fullbrightToggle = WorldTab:Toggle({
	Title = "Fullbright & No Fog (Enforced)",
	Desc = "Locks bright lighting and removes fog continuously",
	Value = false,
	Flag = "Fullbright",
	Callback = function(state)
		if isSyncingUI then return end
		setFullbright(state)
	end,
})
table.insert(FeatureToggles, fullbrightToggle)

WorldTab:Slider({
	Title = "Time of Day (ClockTime)",
	Step = 0.5,
	Value = { Min = 0, Max = 24, Default = math.floor(Lighting.ClockTime) },
	Callback = function(val)
		lockedClockTime = val
		Lighting.ClockTime = val
	end,
})
local timeLockToggle = WorldTab:Toggle({
	Title = "Lock Time of Day",
	Desc = "Stops day/night cycles from overriding your ClockTime",
	Value = false,
	Flag = "LockTime",
	Callback = function(state)
		if isSyncingUI then return end
		setTimeLock(state)
	end,
})
table.insert(FeatureToggles, timeLockToggle)

WorldTab:Colorpicker({
	Title = "Ambient Lighting Tint",
	Default = Lighting.Ambient,
	Callback = function(color)
		lockColors.Ambient = color
		Lighting.Ambient = color
	end,
})
WorldTab:Colorpicker({
	Title = "Outdoor Ambient Tint",
	Default = Lighting.OutdoorAmbient,
	Callback = function(color)
		lockColors.OutdoorAmbient = color
		Lighting.OutdoorAmbient = color
	end,
})
WorldTab:Colorpicker({
	Title = "Fog Color",
	Default = Lighting.FogColor,
	Callback = function(color)
		lockColors.FogColor = color
		Lighting.FogColor = color
	end,
})
local colorLockToggle = WorldTab:Toggle({
	Title = "Lock Lighting Colors",
	Desc = "Enforces your Ambient / Outdoor / Fog colors every frame",
	Value = false,
	Flag = "LockColors",
	Callback = function(state)
		if isSyncingUI then return end
		setColorLock(state)
	end,
})
table.insert(FeatureToggles, colorLockToggle)

WorldTab:Slider({
	Title = "Master Volume (%)",
	Step = 5,
	Value = { Min = 0, Max = 100, Default = 50 },
	Callback = function(val)
		pcall(function()
			UserSettings():GetService("UserGameSettings").MasterVolume = val / 100
		end)
	end,
})
local soundMuteToggle = WorldTab:Toggle({
	Title = "Mute All World Sounds (Reversible)",
	Desc = "Zeroes every Sound's volume and restores it when turned off",
	Value = false,
	Flag = "SoundMute",
	Callback = function(state)
		if isSyncingUI then return end
		setSoundMute(state)
	end,
})
table.insert(FeatureToggles, soundMuteToggle)

-- ============================================================
-- TAB 6: SERVER & MODS
-- ============================================================
UtilitiesTab:Section({ Title = "Client Protection" })
local antiAfkConn = nil
local function setAntiAfk(state)
	if antiAfkConn then antiAfkConn:Disconnect() antiAfkConn = nil end
	if state and LocalPlayer then
		antiAfkConn = connect(LocalPlayer.Idled, function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new())
		end)
	end
end
table.insert(Restorers, function() setAntiAfk(false) end)
local antiAfkToggle = UtilitiesTab:Toggle({
	Title = "Anti-AFK",
	Desc = "Prevents idle kick after 20 minutes",
	Value = false,
	Flag = "AntiAFK",
	Callback = function(state)
		if isSyncingUI then return end
		setAntiAfk(state)
	end,
})
table.insert(FeatureToggles, antiAfkToggle)

local autoReconnectConn, teleportFailConn = nil, nil
local reconnectEnabled = false
local reconnectRetries = 0
local function setAutoReconnect(state)
	reconnectEnabled = state
	reconnectRetries = 0
	if autoReconnectConn then autoReconnectConn:Disconnect() autoReconnectConn = nil end
	if teleportFailConn then teleportFailConn:Disconnect() teleportFailConn = nil end
	if state then
		autoReconnectConn = connect(GuiService.ErrorMessageChanged, function(msg)
			if reconnectEnabled and msg and msg ~= "" then
				task.wait(2)
				doTeleport(function() TeleportService:Teleport(game.PlaceId, LocalPlayer) end)
			end
		end)
		teleportFailConn = connect(TeleportService.TeleportInitFailed, function(player)
			if reconnectEnabled and player == LocalPlayer and reconnectRetries < 3 then
				reconnectRetries += 1
				task.wait(5)
				doTeleport(function() TeleportService:Teleport(game.PlaceId, LocalPlayer) end)
			end
		end)
	end
end
table.insert(Restorers, function() setAutoReconnect(false) end)
local autoReconnectToggle = UtilitiesTab:Toggle({
	Title = "Auto-Reconnect on Disconnect",
	Desc = "Rejoins on connection errors; retries failed teleports up to 3 times",
	Value = false,
	Flag = "AutoReconnect",
	Callback = function(state)
		if isSyncingUI then return end
		setAutoReconnect(state)
	end,
})
table.insert(FeatureToggles, autoReconnectToggle)

UtilitiesTab:Section({ Title = "Teleport Queue (executor)")
local queueToggle = UtilitiesTab:Toggle({
	Title = "Auto-Run Script After Teleport",
	Desc = hasQueue and "Queues your script URL before every Bloxeystrap teleport" or "queue_on_teleport not supported by your executor",
	Value = false,
	Flag = "TeleportQueue",
	Callback = function(state)
		if isSyncingUI then return end
		teleportQueueEnabled = state
	end,
})
table.insert(FeatureToggles, queueToggle)
UtilitiesTab:Input({
	Title = "Script URL to Queue",
	Placeholder = "https://raw.githubusercontent.com/.../script.lua",
	Callback = function(txt) teleportQueueUrl = trim(txt or "") end,
})

UtilitiesTab:Section({ Title = "Server Browser" })
ServerStatusParagraph = UtilitiesTab:Paragraph({ Title = "Server List", Desc = "Press Refresh to fetch public servers." })
UtilitiesTab:Button({ Title = "Refresh Server List", Icon = "refresh-cw", Callback = fetchServers })
ServerDropdown = UtilitiesTab:Dropdown({
	Title = "Select Server",
	Values = { "(none)" },
	Value = "(none)",
	Callback = function(choice) Servers.selected = choice end,
})
UtilitiesTab:Button({
	Title = "Join Selected Server",
	Icon = "navigation",
	Callback = function()
		local id = Servers.selected and Servers.byLabel[Servers.selected]
		if not id then
			notify("Server Browser", "Refresh and select a server first.", "info", 3)
			return
		end
		doTeleport(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, id, LocalPlayer) end)
	end,
})
local joinJobId = ""
UtilitiesTab:Input({
	Title = "Join by JobId",
	Placeholder = "paste a full JobId here",
	Callback = function(txt) joinJobId = trim(txt or "") end,
})
UtilitiesTab:Button({
	Title = "Join JobId",
	Icon = "link",
	Callback = function()
		if joinJobId == "" then
			notify("JobId", "Paste a JobId first.", "info", 3)
			return
		end
		doTeleport(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, joinJobId, LocalPlayer) end)
	end,
})

UtilitiesTab:Section({ Title = "Quick Navigation" })
UtilitiesTab:Button({
	Title = "Rejoin Current Server",
	Icon = "refresh-cw",
	Callback = function()
		doTeleport(function()
			if #Players:GetPlayers() <= 1 then
				TeleportService:Teleport(game.PlaceId, LocalPlayer)
			else
				TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)
			end
		end)
	end,
})
UtilitiesTab:Button({
	Title = "Hop to Lowest-Population Server",
	Icon = "users",
	Callback = function()
		local url = string.format("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Asc&limit=100", game.PlaceId)
		local ok, res = pcall(function() return HttpService:JSONDecode(game:HttpGet(url)) end)
		if ok and res and res.data then
			for _, srv in ipairs(res.data) do
				if srv.id ~= game.JobId and srv.playing > 0 and srv.playing < srv.maxPlayers then
					doTeleport(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, srv.id, LocalPlayer) end)
					return
				end
			end
		end
		notify("Server Hop", "No low-population server found.", "info", 3)
	end,
})
UtilitiesTab:Button({
	Title = "Hop to Random Server",
	Icon = "shuffle",
	Callback = function()
		local url = string.format("https://games.roblox.com/v1/games/%d/servers/Public?sortOrder=Desc&limit=100", game.PlaceId)
		local ok, res = pcall(function() return HttpService:JSONDecode(game:HttpGet(url)) end)
		if ok and res and res.data then
			local candidates = {}
			for _, srv in ipairs(res.data) do
				if srv.id ~= game.JobId and srv.playing < srv.maxPlayers then
					table.insert(candidates, srv.id)
				end
			end
			if #candidates > 0 then
				local pick = candidates[math.random(1, #candidates)]
				doTeleport(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, pick, LocalPlayer) end)
				return
			end
		end
		notify("Server Hop", "No alternative server found.", "info", 3)
	end,
})
UtilitiesTab:Button({
	Title = "Copy Server Join Script",
	Icon = "copy",
	Callback = function()
		local joinScript = string.format(
			'game:GetService("TeleportService"):TeleportToPlaceInstance(%d, "%s", game.Players.LocalPlayer)',
			game.PlaceId, game.JobId)
		if hasClipboard then
			setclipboard(joinScript)
			notify("Copied", "Join script copied to clipboard.", "copy", 3)
		else
			print("[Bloxeystrap Join Script]", joinScript)
			notify("Console", "Join script printed to F9 console.", "info", 3)
		end
	end,
})

-- ============================================================
-- TAB 7: PERFORMANCE (Governor + Benchmark)
-- ============================================================
PerfTab:Section({ Title = "Session Statistics" })
SessionParagraph = PerfTab:Paragraph({ Title = "Session FPS", Desc = "Collecting samples..." })

PerfTab:Section({ Title = "Auto Performance Governor" })
GovernorParagraph = PerfTab:Paragraph({
	Title = "Governor Status",
	Desc = "Status: STOPPED  |  Tier: 0/3\nLive visuals only — your JSON is never modified.",
})
local governorToggle = PerfTab:Toggle({
	Title = "Enable Auto Governor",
	Desc = "Escalates optimization when FPS stays low; relaxes when FPS recovers",
	Value = false,
	Flag = "AutoGovernor",
	Callback = function(state)
		if isSyncingUI then return end
		if state then startGovernor() else stopGovernor() end
	end,
})
table.insert(FeatureToggles, governorToggle)
PerfTab:Slider({
	Title = "Low FPS Threshold (escalate below)",
	Step = 1,
	Value = { Min = 20, Max = 120, Default = 45 },
	Callback = function(val) Governor.low = val end,
})
PerfTab:Slider({
	Title = "High FPS Threshold (relax above)",
	Step = 1,
	Value = { Min = 30, Max = 240, Default = 75 },
	Callback = function(val) Governor.high = val end,
})

PerfTab:Section({ Title = "Benchmark Suite" })
local benchDuration = 10
PerfTab:Slider({
	Title = "Benchmark Duration (seconds)",
	Step = 1,
	Value = { Min = 5, Max = 30, Default = 10 },
	Callback = function(val) benchDuration = val end,
})
BenchParagraph = PerfTab:Paragraph({ Title = "Benchmark Report", Desc = "No benchmarks run yet." })
PerfTab:Button({
	Title = "Start Benchmark",
	Desc = "Measures avg / min / max / 1% low FPS. Governor auto-pauses during the run.",
	Icon = "timer",
	Callback = function() task.spawn(startBenchmark, benchDuration) end,
})
PerfTab:Button({
	Title = "Abort Benchmark",
	Icon = "x",
	Callback = function()
		Bench.abort = true
		notify("Benchmark", "Abort requested.", "info", 2)
	end,
})
PerfTab:Button({
	Title = "Export Benchmark Results",
	Icon = "clipboard",
	Callback = function()
		if #Bench.results == 0 then
			notify("Benchmark", "No results to export.", "info", 3)
			return
		end
		local json = HttpService:JSONEncode(Bench.results)
		if hasClipboard then
			setclipboard(json)
			notify("Exported", "Benchmark results copied to clipboard.", "copy", 3)
		else
			print("[Bloxeystrap Benchmarks]", json)
			notify("Console", "Results printed to F9 console.", "info", 3)
		end
	end,
})

-- ============================================================
-- TAB 8: SETTINGS
-- ============================================================
SettingsTab:Section({ Title = "Appearance" })
SettingsTab:Dropdown({
	Title = "WindUI Theme",
	Values = { "Dark", "Light" },
	Value = "Dark",
	Callback = function(theme) pcall(function() WindUI:SetTheme(theme) end) end,
})

SettingsTab:Section({ Title = "WindUI Config Manager" })
local ConfigManager = Window.ConfigManager
local BloxeyConfig = nil
pcall(function()
	if ConfigManager then BloxeyConfig = ConfigManager:CreateConfig("bloxeystrap_v4") end
end)
SettingsTab:Button({
	Title = "Save UI Config",
	Icon = "save",
	Callback = function()
		local ok = BloxeyConfig and pcall(function() BloxeyConfig:Save() end)
		notify(ok and "Saved" or "Unavailable", ok and "Bloxeystrap UI config saved." or "ConfigManager unavailable.", ok and "check" or "info", 3)
	end,
})
SettingsTab:Button({
	Title = "Load UI Config",
	Icon = "upload",
	Callback = function()
		local ok = BloxeyConfig and pcall(function() BloxeyConfig:Load() end)
		notify(ok and "Loaded" or "Unavailable", ok and "Bloxeystrap UI config restored." or "ConfigManager unavailable.", ok and "check" or "info", 3)
	end,
})

SettingsTab:Section({ Title = "Danger Zone" })
SettingsTab:Button({
	Title = "Unload Bloxeystrap",
	Desc = "Panic-restores everything, disconnects all connections and removes the UI",
	Icon = "power",
	Callback = function() task.spawn(unloadBloxeystrap) end,
})

-- ============================================================
-- TAB 9: DIAGNOSTICS
-- ============================================================
DiagTab:Section({ Title = "Environment" })
DiagTab:Paragraph({
	Title = "Executor & Capabilities",
	Desc = string.format(
		"Executor: %s\nsetfflag [%s] • getfflag [%s] • setfpscap [%s]\nClipboard [%s/%s] • File I/O [%s] • listfiles [%s]\nTeleport queue [%s]",
		executorName,
		hasSetFFlag and "✓" or "✗", hasGetFFlag and "✓" or "✗", hasSetFpsCap and "✓" or "✗",
		hasClipboard and "✓" or "✗", hasGetClipboard and "✓" or "✗",
		hasFileIO and "✓" or "✗", hasListFiles and "✓" or "✗",
		hasQueue and "✓" or "✗"),
})
DiagTab:Button({
	Title = "Copy Full Diagnostics Report",
	Icon = "clipboard",
	Callback = function()
		local report = buildReport()
		if hasClipboard then
			setclipboard(report)
			notify("Diagnostics", "Report copied to clipboard.", "copy", 3)
		else
			print("[Bloxeystrap Diagnostics]\n" .. report)
			notify("Diagnostics", "Report printed to F9 console.", "info", 3)
		end
	end,
})
DiagTab:Button({
	Title = "Save Report to Bloxeystrap/diagnostics.txt",
	Icon = "file-text",
	Callback = function()
		if not hasFileIO then
			notify("Unavailable", "writefile() not supported.", "info", 3)
			return
		end
		ensureFolders()
		local ok = pcall(writefile, REPORT_PATH, buildReport())
		notify(ok and "Saved" or "Failed", ok and REPORT_PATH or "Write error.", ok and "check" or "alert-triangle", 3)
	end,
})
DiagTab:Button({
	Title = "Export Activity Log (last 200 events)",
	Icon = "history",
	Callback = function()
		local text = table.concat(ActivityLog, "\n")
		if hasFileIO then
			ensureFolders()
			pcall(writefile, LOG_PATH, text)
		end
		if hasClipboard then
			setclipboard(text)
			notify("Activity Log", "Copied to clipboard" .. (hasFileIO and " and saved to " .. LOG_PATH or "") .. ".", "copy", 3)
		else
			print("[Bloxeystrap Activity Log]\n" .. text)
			notify("Activity Log", "Printed to F9 console.", "info", 3)
		end
	end,
})

-- ============================================================
-- UI SYNC & REFRESH (assigned to forward declarations)
-- ============================================================
local function syncUIControls()
	isSyncingUI = true
	pcall(function()
		if UIControls.TargetFps then
			setSlider(UIControls.TargetFps, tonumber(ActiveFlags.DFIntTaskSchedulerTargetFps) or 144)
		end
		if UIControls.FrameBuffer then
			setSlider(UIControls.FrameBuffer, tonumber(ActiveFlags.DFIntMaxFrameBufferSize) or 4)
		end
		if UIControls.DisablePostFx then
			setToggle(UIControls.DisablePostFx, toBool(ActiveFlags.FFlagDisablePostFx))
		end
		if UIControls.TextureQuality and ActiveFlags.DFIntTextureQualityOverride ~= nil then
			setSlider(UIControls.TextureQuality, tonumber(ActiveFlags.DFIntTextureQualityOverride) or 2)
		end
		if UIControls.DisableShadows then
			setToggle(UIControls.DisableShadows, tonumber(ActiveFlags.FIntRenderShadowIntensity) == 0)
		end
		if UIControls.DisableGrass then
			setToggle(UIControls.DisableGrass, tonumber(ActiveFlags.FIntFRMMaxGrassDistance) == 0)
		end
		if UIControls.GraySky then
			setToggle(UIControls.GraySky, toBool(ActiveFlags.FFlagDebugSkyGray))
		end
		if UIControls.PotatoLive then
			setToggle(UIControls.PotatoLive, VisualCache.PotatoActive)
		end
		if UIControls.DisableTelemetry then
			setToggle(UIControls.DisableTelemetry, toBool(ActiveFlags.FFlagDebugDisableTelemetryV2Event))
		end
		if UIControls.Freecam then
			setToggle(UIControls.Freecam, Freecam.enabled)
		end
	end)
	isSyncingUI = false
end

refreshStatus = function()
	local memMB = 0
	pcall(function() memMB = math.round(Stats:GetTotalMemoryUsageMb()) end)
	if StatusParagraph then
		setDesc(StatusParagraph, string.format(
			"Active FastFlags: %d  |  Potato: %s  |  Governor tier: %d\n"
			.. "Executor: %s  |  setfflag [%s] • setfpscap [%s] • File I/O [%s]\n"
			.. "Client: Ping %d ms  |  Memory %d MB  |  Undo: %d / Redo: %d",
			getFlagCount(),
			VisualCache.PotatoActive and "ON (Live)" or "OFF",
			Governor.tier,
			executorName,
			hasSetFFlag and "✓" or "JSON-Only",
			hasSetFpsCap and "✓" or "✗",
			hasFileIO and "✓" or "✗",
			getLivePing(), memMB, #UndoStack, #RedoStack))
	end
	if SessionParagraph then
		local avg, low1, n = sessionStats()
		setDesc(SessionParagraph, string.format(
			"Current: %d FPS  |  Session avg: %d FPS  |  1%% low: %d FPS\nSamples: %d (last ~10 min)  |  Uptime: %ds",
			Perf.fps, avg, low1, n, math.floor(os.clock() - Perf.startTime)))
	end
end

refreshAll = function()
	syncUIControls()
	refreshJsonViewer()
	refreshFlagBrowser()
	refreshStatus()
end

-- ============================================================
-- FINALIZE
-- ============================================================
uiReady = true
refreshAll()
pcall(function() HomeTab:Select() end)
notify("Bloxeystrap v4.0", string.format("Loaded with %d FastFlags • Undo, Governor, Freecam, Benchmark & more ready.", getFlagCount()), "zap", 5)
logEvent("Bloxeystrap v4.0 initialized")
