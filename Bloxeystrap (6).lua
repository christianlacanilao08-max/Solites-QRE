--[=[
    Bloxeystrap v4.0 - Roblox FastFlag, Potato Mode & JSON Strap
    UI Library: WindUI by Footagesus (https://github.com/Footagesus/WindUI)

    What's New & Fixed in v4.0:
      - RenderPriority.Last BindToRenderStep for FOV Lock, Infinite Zoom, Shift-Lock, Fullbright & Time Lock
        so game camera/lighting scripts can no longer overwrite them
      - Fullbright now clears Atmosphere Density/Haze, FogStart, Ambient & OutdoorAmbient (restores cleanly)
      - Potato Mode toggle-OFF now clears potato-specific FastFlags & restores WaterWaveSize/WaterReflectance
      - Draggable Performance HUD (FPS, Frame Time ms, Ping, Memory, Active Flags)
      - New features: 3D Render Saver (AFK), Quick FPS Cap buttons, CoreGui clutter toggles,
        Server Info & Session Timer, One-Line setfflag Export, Clear Auto-Load, Safe Keybind,
        Auto-Save JSON toggle, Memory GC Trim, and full Unload/Cleanup button
      - All file names sanitized, all APIs guarded with pcall, and dynamic profile dropdown stays synced
]=]

-- Services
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
local StarterGui = game:GetService("StarterGui")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local LocalPlayer = Players.LocalPlayer
local SessionStartTime = os.clock()

---------------------------------------------------------------------
-- MINIMAL ANIMATED ORANGE LOADING SCREEN
---------------------------------------------------------------------
local Loader = (function()
    local parentGui = nil
    pcall(function()
        parentGui = (type(gethui) == "function" and gethui()) or CoreGui
    end)
    if not parentGui and LocalPlayer then
        parentGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    end
    if not parentGui then
        return {
            SetStatus = function() end,
            Finish = function() end,
        }
    end

    local gui = Instance.new("ScreenGui")
    gui.Name = "BloxeystrapLoader"
    gui.IgnoreGuiInset = true
    gui.ResetOnSpawn = false
    gui.DisplayOrder = 999999
    gui.Parent = parentGui

    -- Fullscreen backdrop
    local backdrop = Instance.new("Frame")
    backdrop.Size = UDim2.fromScale(1, 1)
    backdrop.BackgroundColor3 = Color3.fromHex("#0D0906")
    backdrop.BackgroundTransparency = 1
    backdrop.BorderSizePixel = 0
    backdrop.Parent = gui

    local bgGrad = Instance.new("UIGradient")
    bgGrad.Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.fromHex("#1A0F08")),
        ColorSequenceKeypoint.new(0.5, Color3.fromHex("#0D0906")),
        ColorSequenceKeypoint.new(1, Color3.fromHex("#180D06")),
    })
    bgGrad.Rotation = 135
    bgGrad.Parent = backdrop

    -- Ambient soft orange glow behind emblem
    local glow = Instance.new("Frame")
    glow.AnchorPoint = Vector2.new(0.5, 0.5)
    glow.Position = UDim2.fromScale(0.5, 0.45)
    glow.Size = UDim2.fromOffset(220, 220)
    glow.BackgroundColor3 = Color3.fromHex("#FF7A1A")
    glow.BackgroundTransparency = 1
    glow.BorderSizePixel = 0
    glow.Parent = backdrop

    local glowCorner = Instance.new("UICorner")
    glowCorner.CornerRadius = UDim.new(1, 0)
    glowCorner.Parent = glow

    -- Floating minimal content container
    local container = Instance.new("Frame")
    container.AnchorPoint = Vector2.new(0.5, 0.5)
    container.Position = UDim2.new(0.5, 0, 0.52, 0)
    container.Size = UDim2.fromOffset(320, 210)
    container.BackgroundTransparency = 1
    container.Parent = backdrop

    local containerScale = Instance.new("UIScale")
    containerScale.Scale = 0.88
    containerScale.Parent = container

    -- Orbiting outer ring
    local ringOuter = Instance.new("Frame")
    ringOuter.AnchorPoint = Vector2.new(0.5, 0.5)
    ringOuter.Position = UDim2.new(0.5, 0, 0, 48)
    ringOuter.Size = UDim2.fromOffset(78, 78)
    ringOuter.BackgroundTransparency = 1
    ringOuter.Parent = container

    local ringOuterCorner = Instance.new("UICorner")
    ringOuterCorner.CornerRadius = UDim.new(1, 0)
    ringOuterCorner.Parent = ringOuter

    local ringOuterStroke = Instance.new("UIStroke")
    ringOuterStroke.Thickness = 2
    ringOuterStroke.Color = Color3.fromHex("#FF8A33")
    ringOuterStroke.Transparency = 1
    ringOuterStroke.Parent = ringOuter

    local ringGrad = Instance.new("UIGradient")
    ringGrad.Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.fromHex("#FFB366")),
        ColorSequenceKeypoint.new(0.5, Color3.fromHex("#FF6A00")),
        ColorSequenceKeypoint.new(1, Color3.fromHex("#2B1608")),
    })
    ringGrad.Transparency = NumberSequence.new({
        NumberSequenceKeypoint.new(0, 0),
        NumberSequenceKeypoint.new(0.65, 0.55),
        NumberSequenceKeypoint.new(1, 1),
    })
    ringGrad.Parent = ringOuterStroke

    -- Inner emblem circle
    local badge = Instance.new("Frame")
    badge.AnchorPoint = Vector2.new(0.5, 0.5)
    badge.Position = UDim2.new(0.5, 0, 0, 48)
    badge.Size = UDim2.fromOffset(58, 58)
    badge.BackgroundColor3 = Color3.fromHex("#1A100A")
    badge.BackgroundTransparency = 1
    badge.BorderSizePixel = 0
    badge.Parent = container

    local badgeCorner = Instance.new("UICorner")
    badgeCorner.CornerRadius = UDim.new(1, 0)
    badgeCorner.Parent = badge

    local badgeStroke = Instance.new("UIStroke")
    badgeStroke.Thickness = 1.5
    badgeStroke.Color = Color3.fromHex("#FF7A1A")
    badgeStroke.Transparency = 1
    badgeStroke.Parent = badge

    local badgeText = Instance.new("TextLabel")
    badgeText.Size = UDim2.fromScale(1, 1)
    badgeText.BackgroundTransparency = 1
    badgeText.Font = Enum.Font.GothamBlack
    badgeText.Text = "B"
    badgeText.TextSize = 26
    badgeText.TextColor3 = Color3.fromHex("#FF8C38")
    badgeText.TextTransparency = 1
    badgeText.Parent = badge

    -- Title & Subtitle
    local title = Instance.new("TextLabel")
    title.AnchorPoint = Vector2.new(0.5, 0)
    title.Position = UDim2.new(0.5, 0, 0, 108)
    title.Size = UDim2.new(1, 0, 0, 26)
    title.BackgroundTransparency = 1
    title.Font = Enum.Font.GothamBold
    title.Text = "B L O X E Y S T R A P"
    title.TextSize = 18
    title.TextColor3 = Color3.fromHex("#FFF4EA")
    title.TextTransparency = 1
    title.Parent = container

    local subtitle = Instance.new("TextLabel")
    subtitle.AnchorPoint = Vector2.new(0.5, 0)
    subtitle.Position = UDim2.new(0.5, 0, 0, 132)
    subtitle.Size = UDim2.new(1, 0, 0, 16)
    subtitle.BackgroundTransparency = 1
    subtitle.Font = Enum.Font.GothamMedium
    subtitle.Text = "FASTFLAG & JSON STRAP"
    subtitle.TextSize = 11
    subtitle.TextColor3 = Color3.fromHex("#FF9447")
    subtitle.TextTransparency = 1
    subtitle.Parent = container

    -- Minimal progress bar track
    local track = Instance.new("Frame")
    track.AnchorPoint = Vector2.new(0.5, 0)
    track.Position = UDim2.new(0.5, 0, 0, 164)
    track.Size = UDim2.fromOffset(250, 4)
    track.BackgroundColor3 = Color3.fromHex("#2B1C12")
    track.BackgroundTransparency = 1
    track.BorderSizePixel = 0
    track.ClipsDescendants = true
    track.Parent = container

    local trackCorner = Instance.new("UICorner")
    trackCorner.CornerRadius = UDim.new(1, 0)
    trackCorner.Parent = track

    local fill = Instance.new("Frame")
    fill.Size = UDim2.new(0, 0, 1, 0)
    fill.BackgroundColor3 = Color3.fromHex("#FF7A1A")
    fill.BorderSizePixel = 0
    fill.ClipsDescendants = true
    fill.Parent = track

    local fillCorner = Instance.new("UICorner")
    fillCorner.CornerRadius = UDim.new(1, 0)
    fillCorner.Parent = fill

    local fillGrad = Instance.new("UIGradient")
    fillGrad.Color = ColorSequence.new({
        ColorSequenceKeypoint.new(0, Color3.fromHex("#FF5E00")),
        ColorSequenceKeypoint.new(1, Color3.fromHex("#FFB347")),
    })
    fillGrad.Parent = fill

    -- Specular shimmer sweeping across the progress bar
    local shimmer = Instance.new("Frame")
    shimmer.Size = UDim2.new(0, 60, 1, 0)
    shimmer.Position = UDim2.new(-0.3, 0, 0, 0)
    shimmer.BackgroundColor3 = Color3.fromHex("#FFF0DD")
    shimmer.BackgroundTransparency = 0.45
    shimmer.BorderSizePixel = 0
    shimmer.Parent = track

    local shimmerGrad = Instance.new("UIGradient")
    shimmerGrad.Transparency = NumberSequence.new({
        NumberSequenceKeypoint.new(0, 1),
        NumberSequenceKeypoint.new(0.5, 0.25),
        NumberSequenceKeypoint.new(1, 1),
    })
    shimmerGrad.Parent = shimmer

    -- Status text & percentage
    local statusLabel = Instance.new("TextLabel")
    statusLabel.Position = UDim2.new(0.5, -125, 0, 176)
    statusLabel.Size = UDim2.fromOffset(200, 16)
    statusLabel.BackgroundTransparency = 1
    statusLabel.Font = Enum.Font.Gotham
    statusLabel.Text = "Initializing..."
    statusLabel.TextSize = 11
    statusLabel.TextColor3 = Color3.fromHex("#C8A389")
    statusLabel.TextXAlignment = Enum.TextXAlignment.Left
    statusLabel.TextTransparency = 1
    statusLabel.Parent = container

    local percentLabel = Instance.new("TextLabel")
    percentLabel.Position = UDim2.new(0.5, 75, 0, 176)
    percentLabel.Size = UDim2.fromOffset(50, 16)
    percentLabel.BackgroundTransparency = 1
    percentLabel.Font = Enum.Font.GothamBold
    percentLabel.Text = "0%"
    percentLabel.TextSize = 11
    percentLabel.TextColor3 = Color3.fromHex("#FF9447")
    percentLabel.TextXAlignment = Enum.TextXAlignment.Right
    percentLabel.TextTransparency = 1
    percentLabel.Parent = container

    -- Ambient loops
    local alive = true
    local ringTween = TweenService:Create(
        ringOuter,
        TweenInfo.new(1.5, Enum.EasingStyle.Linear, Enum.EasingDirection.InOut, -1),
        { Rotation = 360 }
    )
    ringTween:Play()

    local shimmerTween = TweenService:Create(
        shimmer,
        TweenInfo.new(1.15, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1),
        { Position = UDim2.new(1.1, 0, 0, 0) }
    )
    shimmerTween:Play()

    local glowTween = TweenService:Create(
        glow,
        TweenInfo.new(1.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
        { Size = UDim2.fromOffset(290, 290), BackgroundTransparency = 0.89 }
    )
    glowTween:Play()

    -- Entrance animation sequence
    TweenService:Create(backdrop, TweenInfo.new(0.35, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
        BackgroundTransparency = 0.04,
    }):Play()
    TweenService:Create(glow, TweenInfo.new(0.55, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
        BackgroundTransparency = 0.93,
    }):Play()
    TweenService:Create(container, TweenInfo.new(0.5, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
        Position = UDim2.fromScale(0.5, 0.5),
    }):Play()
    TweenService:Create(containerScale, TweenInfo.new(0.55, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
        Scale = 1,
    }):Play()
    TweenService:Create(ringOuterStroke, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
        Transparency = 0.1,
    }):Play()
    TweenService:Create(badge, TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
        BackgroundTransparency = 0.08,
    }):Play()
    TweenService:Create(badgeStroke, TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
        Transparency = 0.2,
    }):Play()
    TweenService:Create(badgeText, TweenInfo.new(0.45, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
        TextTransparency = 0,
    }):Play()
    task.delay(0.1, function()
        if not alive then return end
        TweenService:Create(title, TweenInfo.new(0.45, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
            TextTransparency = 0,
            Position = UDim2.new(0.5, 0, 0, 100),
        }):Play()
        TweenService:Create(subtitle, TweenInfo.new(0.5, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
            TextTransparency = 0.15,
            Position = UDim2.new(0.5, 0, 0, 126),
        }):Play()
        TweenService:Create(track, TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
            BackgroundTransparency = 0.15,
        }):Play()
        TweenService:Create(statusLabel, TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
            TextTransparency = 0,
        }):Play()
        TweenService:Create(percentLabel, TweenInfo.new(0.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
            TextTransparency = 0,
        }):Play()
    end)

    local function setStatus(text, progress)
        if not alive then return end
        local p = math.clamp(progress or 0, 0, 1)
        pcall(function()
            statusLabel.Text = text
            percentLabel.Text = string.format("%d%%", math.round(p * 100))
            TweenService:Create(fill, TweenInfo.new(0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
                Size = UDim2.new(p, 0, 1, 0),
            }):Play()
        end)
    end

    local function finish()
        if not alive then return end
        alive = false
        pcall(function()
            statusLabel.Text = "Ready"
            percentLabel.Text = "100%"
            TweenService:Create(fill, TweenInfo.new(0.25, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
                Size = UDim2.new(1, 0, 1, 0),
            }):Play()
        end)
        task.wait(0.28)
        pcall(function()
            ringTween:Cancel()
            shimmerTween:Cancel()
            glowTween:Cancel()
            local fadeInfo = TweenInfo.new(0.45, Enum.EasingStyle.Quint, Enum.EasingDirection.InOut)
            TweenService:Create(containerScale, fadeInfo, { Scale = 1.08 }):Play()
            TweenService:Create(container, fadeInfo, { Position = UDim2.fromScale(0.5, 0.46) }):Play()
            TweenService:Create(backdrop, fadeInfo, { BackgroundTransparency = 1 }):Play()
            TweenService:Create(glow, fadeInfo, { BackgroundTransparency = 1, Size = UDim2.fromOffset(360, 360) }):Play()
            TweenService:Create(ringOuterStroke, fadeInfo, { Transparency = 1 }):Play()
            TweenService:Create(ringOuter, fadeInfo, { Size = UDim2.fromOffset(115, 115) }):Play()
            TweenService:Create(badge, fadeInfo, { BackgroundTransparency = 1 }):Play()
            TweenService:Create(badgeStroke, fadeInfo, { Transparency = 1 }):Play()
            TweenService:Create(badgeText, fadeInfo, { TextTransparency = 1 }):Play()
            TweenService:Create(title, fadeInfo, { TextTransparency = 1 }):Play()
            TweenService:Create(subtitle, fadeInfo, { TextTransparency = 1 }):Play()
            TweenService:Create(track, fadeInfo, { BackgroundTransparency = 1 }):Play()
            TweenService:Create(fill, fadeInfo, { BackgroundTransparency = 1 }):Play()
            TweenService:Create(shimmer, fadeInfo, { BackgroundTransparency = 1 }):Play()
            TweenService:Create(statusLabel, fadeInfo, { TextTransparency = 1 }):Play()
            TweenService:Create(percentLabel, fadeInfo, { TextTransparency = 1 }):Play()
        end)
        task.wait(0.5)
        pcall(function() gui:Destroy() end)
    end

    return {
        SetStatus = setStatus,
        Finish = finish,
    }
end)()

Loader.SetStatus("Loading WindUI library...", 0.25)

-- Load WindUI
local WindUI = loadstring(game:HttpGet("https://github.com/Footagesus/WindUI/releases/latest/download/main.lua"))()

Loader.SetStatus("Applying orange theme...", 0.55)

-- Register Custom Minimal Orange Theme
pcall(function()
    WindUI:AddTheme({
        Name = "BloxeyOrange",
        Accent = Color3.fromHex("#FF7A1A"),
        Dialog = Color3.fromHex("#1A120C"),
        Outline = Color3.fromHex("#FF8C38"),
        Text = Color3.fromHex("#FFF4EA"),
        Placeholder = Color3.fromHex("#C29D84"),
        Background = Color3.fromHex("#120D09"),
        Button = Color3.fromHex("#2B1B10"),
        Icon = Color3.fromHex("#FFA04D"),
    })
end)

-- Environment capability detection
local hasSetFFlag = type(setfflag) == "function"
local hasGetFFlag = type(getfflag) == "function"
local hasSetFpsCap = type(setfpscap) == "function"
local hasClipboard = type(setclipboard) == "function"
local hasFileIO = type(writefile) == "function" and type(readfile) == "function" and type(isfile) == "function"
local hasDelFile = type(delfile) == "function"
local hasFolders = type(makefolder) == "function" and type(isfolder) == "function"
local hasListFiles = type(listfiles) == "function"

-- Paths
local ROOT_FOLDER = "Bloxeystrap"
local SETTINGS_FOLDER = ROOT_FOLDER .. "/ClientSettings"
local PROFILES_FOLDER = ROOT_FOLDER .. "/Profiles"
local CLIENT_SETTINGS_PATH = SETTINGS_FOLDER .. "/ClientAppSettings.json"
local IMPORT_JSON_PATH = ROOT_FOLDER .. "/import.json"
local AUTOLOAD_PATH = ROOT_FOLDER .. "/autoload.txt"

local function ensureFolders()
    if not hasFolders then return end
    pcall(function()
        if not isfolder(ROOT_FOLDER) then makefolder(ROOT_FOLDER) end
        if not isfolder(SETTINGS_FOLDER) then makefolder(SETTINGS_FOLDER) end
        if not isfolder(PROFILES_FOLDER) then makefolder(PROFILES_FOLDER) end
    end)
end
ensureFolders()

local function sanitizeFileName(name)
    local cleaned = tostring(name or ""):gsub("[^%w_%-]", "_")
    cleaned = cleaned:gsub("^_+", ""):gsub("_+$", "")
    return cleaned ~= "" and cleaned or "profile"
end

local function safeUnbind(name)
    pcall(function()
        RunService:UnbindFromRenderStep(name)
    end)
end

-- State
local ActiveFlags = {}
local UIControls = {}
local Connections = {}
local isSyncingUI = false
local autoSaveEnabled = false
local activeToggleKey = Enum.KeyCode.RightShift

-- RenderStep binding names (for guaranteed clean unload)
local BIND_NAMES = {
    FOV = "Bloxeystrap_FOVLock",
    InfZoom = "Bloxeystrap_InfZoom",
    ShiftLock = "Bloxeystrap_ShiftLock",
    Fullbright = "Bloxeystrap_Fullbright",
    TimeLock = "Bloxeystrap_TimeLock",
}

-- Visual & Engine Cache for clean restoration
local VisualCache = {
    PotatoActive = false,
    DescendantConn = nil,
    Materials = {},
    CastShadows = {},
    Reflectances = {},
    EffectsEnabled = {},
    Transparencies = {},
    AtmosphereBackup = {}, -- [Atmosphere] = { Density, Haze }
    SkyBackup = nil,
    OrigGlobalShadows = Lighting.GlobalShadows,
    OrigShadowSoftness = Lighting.ShadowSoftness,
    OrigFogStart = Lighting.FogStart,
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
    OrigFOV = Workspace.CurrentCamera and Workspace.CurrentCamera.FieldOfView or 70,
}

pcall(function()
    if Workspace.Terrain then
        VisualCache.OrigTerrainDecoration = Workspace.Terrain.Decoration
        VisualCache.OrigWaterWaveSize = Workspace.Terrain.WaterWaveSize
        VisualCache.OrigWaterReflectance = Workspace.Terrain.WaterReflectance
    end
end)

-- Presets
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
}

---------------------------------------------------------------------
-- FASTFLAG & JSON HELPERS
---------------------------------------------------------------------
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
        if dataPing then
            ping = math.round(dataPing:GetValue())
        end
    end)
    return ping
end

local function encodePrettyJSON(tbl)
    local keys = {}
    for k in pairs(tbl) do
        if k ~= "BloxeyPotatoLive" then
            table.insert(keys, k)
        end
    end
    table.sort(keys)
    if #keys == 0 then return "{}" end

    local lines = { "{" }
    for i, k in ipairs(keys) do
        local comma = (i < #keys) and "," or ""
        table.insert(lines, string.format("  %s: %s%s", HttpService:JSONEncode(k), HttpService:JSONEncode(tbl[k]), comma))
    end
    table.insert(lines, "}")
    return table.concat(lines, "\n")
end

local function encodeSetFFlagLua()
    local keys = {}
    for k in pairs(ActiveFlags) do
        if k ~= "BloxeyPotatoLive" then
            table.insert(keys, k)
        end
    end
    table.sort(keys)
    if #keys == 0 then return "-- No active FastFlags" end

    local lines = { "-- Bloxeystrap v4.0 FastFlag Export" }
    for _, k in ipairs(keys) do
        table.insert(lines, string.format("pcall(setfflag, %q, %q)", k, formatFlagValue(ActiveFlags[k])))
    end
    return table.concat(lines, "\n")
end

local function saveClientAppSettings()
    if not hasFileIO then return false, "writefile() not supported." end
    ensureFolders()
    local ok, err = pcall(writefile, CLIENT_SETTINGS_PATH, encodePrettyJSON(ActiveFlags))
    return ok, ok and CLIENT_SETTINGS_PATH or tostring(err)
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
    if autoSaveEnabled and not isSyncingUI then
        saveClientAppSettings()
    end
end

local function getPreferredGraphicsAPI()
    if ActiveFlags.FFlagDebugGraphicsPreferD3D11 == true then return "Direct3D 11" end
    if ActiveFlags.FFlagDebugGraphicsPreferD3D11FL10 == true then return "Direct3D 10" end
    if ActiveFlags.FFlagDebugGraphicsPreferVulkan == true then return "Vulkan" end
    if ActiveFlags.FFlagDebugGraphicsPreferOpenGL == true then return "OpenGL" end
    return "Default"
end

---------------------------------------------------------------------
-- LIVE POTATO MODE & VISUAL ENGINE
---------------------------------------------------------------------
local function optimizeInstanceForPotato(inst)
    if inst:IsA("BasePart") then
        if VisualCache.Materials[inst] == nil then
            VisualCache.Materials[inst] = inst.Material
            VisualCache.CastShadows[inst] = inst.CastShadow
            VisualCache.Reflectances[inst] = inst.Reflectance
        end
        inst.Material = Enum.Material.SmoothPlastic
        inst.CastShadow = false
        inst.Reflectance = 0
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

    if enabled then
        Lighting.GlobalShadows = false
        Lighting.ShadowSoftness = 0
        for _, fx in ipairs(Lighting:GetChildren()) do
            if fx:IsA("PostEffect") then
                if VisualCache.EffectsEnabled[fx] == nil then VisualCache.EffectsEnabled[fx] = fx.Enabled end
                fx.Enabled = false
            elseif fx:IsA("Atmosphere") then
                if VisualCache.AtmosphereBackup[fx] == nil then
                    VisualCache.AtmosphereBackup[fx] = { Density = fx.Density, Haze = fx.Haze }
                end
                fx.Density = 0
                fx.Haze = 0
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
                if not VisualCache.PotatoActive then break end
                pcall(optimizeInstanceForPotato, inst)
                if i % 400 == 0 then task.wait() end
            end
        end)

        if not VisualCache.DescendantConn then
            VisualCache.DescendantConn = Workspace.DescendantAdded:Connect(function(inst)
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
        for fx, saved in pairs(VisualCache.AtmosphereBackup) do
            if fx and fx.Parent then
                pcall(function()
                    fx.Density = saved.Density
                    fx.Haze = saved.Haze
                end)
            end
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
            for inst, trans in pairs(VisualCache.Transparencies) do
                if inst and inst.Parent then pcall(function() inst.Transparency = trans end) end
            end
            for inst, en in pairs(VisualCache.EffectsEnabled) do
                if inst and inst.Parent then pcall(function() inst.Enabled = en end) end
            end
            table.clear(VisualCache.Materials)
            table.clear(VisualCache.CastShadows)
            table.clear(VisualCache.Reflectances)
            table.clear(VisualCache.Transparencies)
            table.clear(VisualCache.EffectsEnabled)
            table.clear(VisualCache.AtmosphereBackup)
        end)
    end
end

local function setGraySkyLive(enabled)
    if enabled then
        if not VisualCache.SkyBackup then
            local existingSky = Lighting:FindFirstChildOfClass("Sky")
            if existingSky then
                VisualCache.SkyBackup = existingSky:Clone()
                existingSky:Destroy()
            end
        end
        Lighting.FogColor = Color3.fromRGB(165, 165, 165)
        Lighting.OutdoorAmbient = Color3.fromRGB(150, 150, 150)
    else
        if VisualCache.SkyBackup and not Lighting:FindFirstChildOfClass("Sky") then
            VisualCache.SkyBackup:Clone().Parent = Lighting
            VisualCache.SkyBackup = nil
        end
        Lighting.FogColor = VisualCache.OrigFogColor
        Lighting.OutdoorAmbient = VisualCache.OrigOutdoorAmbient
    end
end

local function applyLiveSideEffectsFromFlags()
    local fps = tonumber(ActiveFlags.DFIntTaskSchedulerTargetFps)
    if fps and hasSetFpsCap then pcall(setfpscap, fps) end

    if ActiveFlags.FFlagDisablePostFx ~= nil then
        local disable = ActiveFlags.FFlagDisablePostFx == true or ActiveFlags.FFlagDisablePostFx == "True"
        for _, fx in ipairs(Lighting:GetChildren()) do
            if fx:IsA("PostEffect") then fx.Enabled = not disable end
        end
    end

    if ActiveFlags.FIntRenderShadowIntensity ~= nil then
        Lighting.GlobalShadows = (tonumber(ActiveFlags.FIntRenderShadowIntensity) or 1) > 0
    end

    if ActiveFlags.FIntFRMMaxGrassDistance ~= nil then
        local grassDist = tonumber(ActiveFlags.FIntFRMMaxGrassDistance) or 150
        pcall(function()
            if Workspace.Terrain then Workspace.Terrain.Decoration = grassDist > 0 end
        end)
    end

    if ActiveFlags.FFlagDebugSkyGray ~= nil then
        setGraySkyLive(ActiveFlags.FFlagDebugSkyGray == true or ActiveFlags.FFlagDebugSkyGray == "True")
    end

    local potato = ActiveFlags.BloxeyPotatoLive == true
        or (tonumber(ActiveFlags.DFIntTextureQualityOverride) == 0 and tonumber(ActiveFlags.FIntDebugTextureManagerSkipMips) == -1)
    setLivePotatoMode(potato)
end

local function refreshJsonViewer()
    if not UIControls.JsonViewer then return end
    local formatted = encodePrettyJSON(ActiveFlags)
    pcall(function()
        if type(UIControls.JsonViewer.SetCode) == "function" then
            UIControls.JsonViewer:SetCode(formatted)
        elseif type(UIControls.JsonViewer.SetDesc) == "function" then
            UIControls.JsonViewer:SetDesc(formatted)
        end
    end)
end

local function syncUIControls()
    isSyncingUI = true
    pcall(function()
        if UIControls.TargetFps and ActiveFlags.DFIntTaskSchedulerTargetFps then
            UIControls.TargetFps:Set(tonumber(ActiveFlags.DFIntTaskSchedulerTargetFps) or 144)
        end
        if UIControls.DisablePostFx then
            UIControls.DisablePostFx:Set(ActiveFlags.FFlagDisablePostFx == true or ActiveFlags.FFlagDisablePostFx == "True")
        end
        if UIControls.TextureQuality and ActiveFlags.DFIntTextureQualityOverride ~= nil then
            UIControls.TextureQuality:Set(tonumber(ActiveFlags.DFIntTextureQualityOverride) or 2)
        end
        if UIControls.DisableShadows then
            UIControls.DisableShadows:Set(tonumber(ActiveFlags.FIntRenderShadowIntensity) == 0)
        end
        if UIControls.DisableGrass then
            UIControls.DisableGrass:Set(tonumber(ActiveFlags.FIntFRMMaxGrassDistance) == 0)
        end
        if UIControls.GraySky then
            UIControls.GraySky:Set(ActiveFlags.FFlagDebugSkyGray == true or ActiveFlags.FFlagDebugSkyGray == "True")
        end
        if UIControls.PotatoLive then
            UIControls.PotatoLive:Set(VisualCache.PotatoActive)
        end
        if UIControls.DisableTelemetry then
            UIControls.DisableTelemetry:Set(ActiveFlags.FFlagDebugDisableTelemetryV2Event == true)
        end
        if UIControls.GraphicsAPI and type(UIControls.GraphicsAPI.Select) == "function" then
            UIControls.GraphicsAPI:Select(getPreferredGraphicsAPI())
        end
    end)
    refreshJsonViewer()
    isSyncingUI = false
end

local function applyFlagTable(flagTable, replaceExisting)
    if replaceExisting then ActiveFlags = {} end
    local count = 0
    for k, v in pairs(flagTable) do
        applySingleFFlag(k, v)
        count += 1
    end
    applyLiveSideEffectsFromFlags()
    syncUIControls()
    if autoSaveEnabled then saveClientAppSettings() end
    return count
end

-- Startup loader (autoload profile if set, otherwise ClientAppSettings.json)
local function Loader.SetStatus("Loading saved FastFlags...", 0.78)
loadStartupSettings()
    if hasFileIO and isfile(AUTOLOAD_PATH) then
        local okName, profName = pcall(readfile, AUTOLOAD_PATH)
        if okName and profName then
            profName = profName:gsub("^%s+", ""):gsub("%s+$", "")
            if profName ~= "" then
                local profPath = string.format("%s/%s.json", PROFILES_FOLDER, profName)
                if isfile(profPath) then
                    local okDec, dec = pcall(HttpService.JSONDecode, HttpService, readfile(profPath))
                    if okDec and type(dec) == "table" then
                        applyFlagTable(dec, true)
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
                applyFlagTable(dec, true)
            end
        end
    end
end
loadStartupSettings()

---------------------------------------------------------------------
-- DRAGGABLE LIVE PERFORMANCE HUD OVERLAY
---------------------------------------------------------------------
local PerfHudGui = nil
local PerfHudConn = nil

local function makeDraggable(frame)
    local dragging, dragInput, dragStart, startPos = false, nil, nil, nil
    frame.InputBegan:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
            dragging = true
            dragStart = input.Position
            startPos = frame.Position
            input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    dragging = false
                end
            end)
        end
    end)
    frame.InputChanged:Connect(function(input)
        if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
            dragInput = input
        end
    end)
    table.insert(Connections, UserInputService.InputChanged:Connect(function(input)
        if input == dragInput and dragging then
            local delta = input.Position - dragStart
            frame.Position = UDim2.new(
                startPos.X.Scale,
                startPos.X.Offset + delta.X,
                startPos.Y.Scale,
                startPos.Y.Offset + delta.Y
            )
        end
    end))
end

local function setPerfHud(enabled)
    if PerfHudConn then PerfHudConn:Disconnect() PerfHudConn = nil end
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
    frame.Size = UDim2.new(0, 310, 0, 28)
    frame.Position = UDim2.new(0, 14, 0, 14)
    frame.BackgroundColor3 = Color3.fromRGB(16, 16, 22)
    frame.BackgroundTransparency = 0.18
    frame.BorderSizePixel = 0
    frame.Active = true
    frame.Parent = gui

    local corner = Instance.new("UICorner")
    corner.CornerRadius = UDim.new(0, 8)
    corner.Parent = frame

    local stroke = Instance.new("UIStroke")
    stroke.Color = Color3.fromRGB(255, 132, 43)
    stroke.Transparency = 0.55
    stroke.Thickness = 1
    stroke.Parent = frame

    local label = Instance.new("TextLabel")
    label.Size = UDim2.new(1, -14, 1, 0)
    label.Position = UDim2.new(0, 8, 0, 0)
    label.BackgroundTransparency = 1
    label.Font = Enum.Font.Code
    label.TextSize = 12
    label.TextColor3 = Color3.fromRGB(235, 240, 255)
    label.TextXAlignment = Enum.TextXAlignment.Left
    label.Text = "Bloxeystrap v4.0 • initializing..."
    label.Parent = frame

    makeDraggable(frame)
    PerfHudGui = gui

    local frameCount, elapsed = 0, 0
    PerfHudConn = RunService.RenderStepped:Connect(function(dt)
        frameCount += 1
        elapsed += dt
        if elapsed >= 0.4 then
            local fps = math.round(frameCount / elapsed)
            local ft = (elapsed / math.max(frameCount, 1)) * 1000
            local ping = getLivePing()
            local mem = 0
            pcall(function() mem = math.round(Stats:GetTotalMemoryUsageMb()) end)
            label.Text = string.format("FPS %d (%.1fms) | %dms | %dMB | %d Flags", fps, ft, ping, mem, getFlagCount())
            frameCount = 0
            elapsed = 0
        end
    end)
end

---------------------------------------------------------------------
-- WINDOW & ORGANIZED SIDEBAR
---------------------------------------------------------------------
local Window = WindUI:CreateWindow({
    Title = "Bloxeystrap",
    Icon = "zap",
    Author = "v4.0 • FastFlag & JSON Strap",
    Folder = "Bloxeystrap",
    Theme = "BloxeyOrange",
})

pcall(function()
    WindUI:SetTheme("BloxeyOrange")
end)

pcall(function()
    if type(Window.SetToggleKey) == "function" then
        Window:SetToggleKey(activeToggleKey)
    end
end)

Window:CreateTopbarButton("theme-toggle", "palette", function()
    local current = WindUI:GetCurrentTheme()
    if current == "BloxeyOrange" then
        WindUI:SetTheme("Dark")
    elseif current == "Dark" then
        WindUI:SetTheme("Light")
    else
        WindUI:SetTheme("BloxeyOrange")
    end
end, 990)

Window:Section({ Title = "Overview" })
local HomeTab = Window:Tab({ Title = "Dashboard", Icon = "layout-dashboard", Desc = "Telemetry, HUD & quick presets" })

Window:Section({ Title = "FastFlags & Engine" })
local GraphicsTab = Window:Tab({ Title = "Graphics & Potato", Icon = "monitor", Desc = "FPS, Potato Mode & visual FastFlags" })
local NetworkTab = Window:Tab({ Title = "Engine & Custom", Icon = "cpu", Desc = "Frame buffer, telemetry & custom flags" })
local JsonTab = Window:Tab({ Title = "JSON & Profiles", Icon = "braces", Desc = "Live Code viewer & profile manager" })

Window:Section({ Title = "Client & World" })
local WorldTab = Window:Tab({ Title = "Camera & Lighting", Icon = "sun", Desc = "Infinite Zoom, FOV, Fullbright & audio" })
local UtilitiesTab = Window:Tab({ Title = "Server & Mods", Icon = "wrench", Desc = "AFK tools, CoreGui & server navigation" })

Window:Section({ Title = "Configuration" })
local SettingsTab = Window:Tab({ Title = "Settings", Icon = "settings", Desc = "Keybind, theme, ConfigManager & unload" })

---------------------------------------------------------------------
-- TAB 1: DASHBOARD
---------------------------------------------------------------------
HomeTab:Section({ Title = "Live System & Strap Diagnostics" })

local StatusParagraph = HomeTab:Paragraph({
    Title = "Bloxeystrap v4.0",
    Desc = "Initializing...",
})

local function formatUptime(secs)
    local h = math.floor(secs / 3600)
    local m = math.floor((secs % 3600) / 60)
    local s = math.floor(secs % 60)
    return string.format("%02d:%02d:%02d", h, m, s)
end

local function refreshStatus()
    local memMB = 0
    pcall(function() memMB = math.round(Stats:GetTotalMemoryUsageMb()) end)
    local autoload = "None"
    if hasFileIO and isfile(AUTOLOAD_PATH) then
        local ok, txt = pcall(readfile, AUTOLOAD_PATH)
        if ok and txt and txt:gsub("%s+", "") ~= "" then
            autoload = txt:gsub("%s+", "")
        end
    end
    StatusParagraph:SetDesc(string.format(
        "Active FastFlags: %d  |  Potato Mode: %s  |  Auto-Load: %s\n"
        .. "APIs: setfflag [%s] • setfpscap [%s] • File I/O [%s]\n"
        .. "Client: Ping %d ms  |  Memory %d MB  |  Session %s\n"
        .. "Server: %d/%d players  |  PlaceId %d",
        getFlagCount(),
        VisualCache.PotatoActive and "ON (Live)" or "OFF",
        autoload,
        hasSetFFlag and "✓" or "JSON-Only",
        hasSetFpsCap and "✓" or "✗",
        hasFileIO and "✓" or "✗",
        getLivePing(),
        memMB,
        formatUptime(os.clock() - SessionStartTime),
        #Players:GetPlayers(),
        Players.MaxPlayers,
        game.PlaceId
    ))
end
refreshStatus()

HomeTab:Toggle({
    Title = "Draggable Performance HUD",
    Desc = "Live FPS, frame time (ms), Ping, Memory & Flag count bar (drag to move)",
    Value = false,
    Flag = "PerfHUD",
    Callback = setPerfHud,
})

HomeTab:Button({
    Title = "Refresh Telemetry",
    Icon = "refresh-cw",
    Callback = refreshStatus,
})

HomeTab:Button({
    Title = "Trim Memory (GC Collect)",
    Desc = "Runs Luau garbage collection and refreshes memory usage",
    Icon = "sparkles",
    Callback = function()
        local before = 0
        pcall(function() before = math.round(Stats:GetTotalMemoryUsageMb()) end)
        pcall(collectgarbage, "collect")
        task.wait(0.1)
        local after = 0
        pcall(function() after = math.round(Stats:GetTotalMemoryUsageMb()) end)
        refreshStatus()
        WindUI:Notify({
            Title = "Memory Trimmed",
            Content = string.format("Before: %d MB → After: %d MB", before, after),
            Duration = 3,
        })
    end,
})

HomeTab:Section({ Title = "Quick Strap Presets" })

local selectedPreset = "Max FPS (Esports)"
local presetReplaceMode = true

HomeTab:Dropdown({
    Title = "Preset Profile",
    Values = { "Max FPS (Esports)", "Balanced", "Ultra Visuals", "Potato Mode (Extreme FPS)" },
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
    Desc = "Applies FastFlags, syncs UI, updates live visuals, and saves JSON",
    Icon = "play",
    Callback = function()
        local presetData = Presets[selectedPreset]
        if not presetData then return end
        local count = applyFlagTable(presetData, presetReplaceMode)
        saveClientAppSettings()
        refreshStatus()
        WindUI:Notify({ Title = "Preset Applied", Content = string.format("'%s' active (%d flags).", selectedPreset, count), Icon = "check", Duration = 4 })
    end,
})

HomeTab:Button({
    Title = "Reset All Flags & Restore Visuals",
    Desc = "Clears ClientAppSettings.json and restores Potato Mode & Sky changes",
    Icon = "rotate-ccw",
    Callback = function()
        ActiveFlags = {}
        setLivePotatoMode(false)
        setGraySkyLive(false)
        Lighting.GlobalShadows = VisualCache.OrigGlobalShadows
        for _, fx in ipairs(Lighting:GetChildren()) do
            if fx:IsA("PostEffect") then fx.Enabled = true end
        end
        saveClientAppSettings()
        syncUIControls()
        refreshStatus()
        WindUI:Notify({ Title = "Reset Complete", Content = "Flags cleared and visuals restored.", Icon = "check", Duration = 3 })
    end,
})

---------------------------------------------------------------------
-- TAB 2: GRAPHICS & POTATO MODE
---------------------------------------------------------------------
GraphicsTab:Section({ Title = "Live Potato Mode Engine" })

UIControls.PotatoLive = GraphicsTab:Toggle({
    Title = "Enable Live Potato Mode",
    Desc = "Strips textures, decals, particles, 3D grass, water waves & shadows (reversible)",
    Value = VisualCache.PotatoActive,
    Flag = "PotatoLive",
    Callback = function(state)
        if isSyncingUI then return end
        setLivePotatoMode(state)
        if state then
            applyFlagTable(Presets["Potato Mode (Extreme FPS)"], false)
        else
            ActiveFlags.BloxeyPotatoLive = nil
            ActiveFlags.FIntDebugTextureManagerSkipMips = nil
            ActiveFlags.DFIntTextureCompositorActiveJobs = nil
            ActiveFlags.DFIntTextureQualityOverride = 2
            ActiveFlags.FIntRenderShadowIntensity = 1
            ActiveFlags.FFlagDisablePostFx = false
            ActiveFlags.FFlagDebugSkyGray = false
            setGraySkyLive(false)
            applyLiveSideEffectsFromFlags()
            syncUIControls()
        end
        saveClientAppSettings()
        refreshJsonViewer()
        refreshStatus()
    end,
})

GraphicsTab:Section({ Title = "Frame Rate & Renderer" })

UIControls.TargetFps = GraphicsTab:Slider({
    Title = "Target FPS Cap (DFIntTaskSchedulerTargetFps)",
    Step = 1,
    Value = { Min = 30, Max = 360, Default = tonumber(ActiveFlags.DFIntTaskSchedulerTargetFps) or 144 },
    Callback = function(val)
        if isSyncingUI then return end
        applySingleFFlag("DFIntTaskSchedulerTargetFps", val)
        if hasSetFpsCap then pcall(setfpscap, val) end
        refreshJsonViewer()
        refreshStatus()
    end,
})

GraphicsTab:Dropdown({
    Title = "Quick FPS Cap Preset",
    Values = { "60", "120", "144", "240", "360", "Unlimited (999)" },
    Value = "144",
    Callback = function(choice)
        local fpsNum = (choice == "Unlimited (999)") and 999 or (tonumber(choice) or 144)
        applySingleFFlag("DFIntTaskSchedulerTargetFps", fpsNum)
        if hasSetFpsCap then pcall(setfpscap, fpsNum == 999 and 0 or fpsNum) end
        syncUIControls()
        refreshStatus()
    end,
})

UIControls.GraphicsAPI = GraphicsTab:Dropdown({
    Title = "Preferred Graphics API",
    Values = { "Default", "Direct3D 11", "Direct3D 10", "Vulkan", "OpenGL" },
    Value = getPreferredGraphicsAPI(),
    Callback = function(api)
        if isSyncingUI then return end
        applyFlagTable({
            FFlagDebugGraphicsPreferD3D11 = (api == "Direct3D 11"),
            FFlagDebugGraphicsPreferD3D11FL10 = (api == "Direct3D 10"),
            FFlagDebugGraphicsPreferVulkan = (api == "Vulkan"),
            FFlagDebugGraphicsPreferOpenGL = (api == "OpenGL"),
        }, false)
        refreshStatus()
    end,
})

GraphicsTab:Section({ Title = "Granular Visual FastFlags" })

UIControls.DisablePostFx = GraphicsTab:Toggle({
    Title = "Disable PostFX (FFlagDisablePostFx)",
    Desc = "Turns off Bloom, Blur, SunRays & ColorCorrection live",
    Value = ActiveFlags.FFlagDisablePostFx == true,
    Flag = "DisablePostFx",
    Callback = function(state)
        if isSyncingUI then return end
        applySingleFFlag("FFlagDisablePostFx", state)
        applyLiveSideEffectsFromFlags()
        refreshJsonViewer()
        refreshStatus()
    end,
})

UIControls.TextureQuality = GraphicsTab:Slider({
    Title = "Texture Quality Override (0 = Lowest, 3 = Max)",
    Step = 1,
    Value = { Min = 0, Max = 3, Default = tonumber(ActiveFlags.DFIntTextureQualityOverride) or 2 },
    Callback = function(val)
        if isSyncingUI then return end
        applySingleFFlag("DFIntTextureQualityOverride", val)
        refreshJsonViewer()
        refreshStatus()
    end,
})

UIControls.DisableShadows = GraphicsTab:Toggle({
    Title = "Disable Global Shadows (FIntRenderShadowIntensity = 0)",
    Value = tonumber(ActiveFlags.FIntRenderShadowIntensity) == 0,
    Flag = "DisableShadows",
    Callback = function(state)
        if isSyncingUI then return end
        applySingleFFlag("FIntRenderShadowIntensity", state and 0 or 1)
        Lighting.GlobalShadows = not state
        refreshJsonViewer()
        refreshStatus()
    end,
})

UIControls.DisableGrass = GraphicsTab:Toggle({
    Title = "Disable 3D Terrain Grass",
    Value = tonumber(ActiveFlags.FIntFRMMaxGrassDistance) == 0,
    Flag = "DisableGrass",
    Callback = function(state)
        if isSyncingUI then return end
        applySingleFFlag("FIntFRMMinGrassDistance", state and 0 or 50)
        applySingleFFlag("FIntFRMMaxGrassDistance", state and 0 or 150)
        pcall(function()
            if Workspace.Terrain then Workspace.Terrain.Decoration = not state end
        end)
        refreshJsonViewer()
        refreshStatus()
    end,
})

UIControls.GraySky = GraphicsTab:Toggle({
    Title = "Gray Skybox (FFlagDebugSkyGray)",
    Value = ActiveFlags.FFlagDebugSkyGray == true,
    Flag = "GraySky",
    Callback = function(state)
        if isSyncingUI then return end
        applySingleFFlag("FFlagDebugSkyGray", state)
        setGraySkyLive(state)
        refreshJsonViewer()
        refreshStatus()
    end,
})

---------------------------------------------------------------------
-- TAB 3: ENGINE & CUSTOM FLAGS
---------------------------------------------------------------------
NetworkTab:Section({ Title = "Engine & Telemetry Flags" })

NetworkTab:Slider({
    Title = "Max Frame Buffer Size (DFIntMaxFrameBufferSize)",
    Step = 1,
    Value = { Min = 1, Max = 10, Default = tonumber(ActiveFlags.DFIntMaxFrameBufferSize) or 4 },
    Callback = function(val)
        applySingleFFlag("DFIntMaxFrameBufferSize", val)
        refreshJsonViewer()
        refreshStatus()
    end,
})

UIControls.DisableTelemetry = NetworkTab:Toggle({
    Title = "Disable Client Telemetry",
    Desc = "Disables V2 counter, event, and stat telemetry flags",
    Value = ActiveFlags.FFlagDebugDisableTelemetryV2Event == true,
    Flag = "DisableTelemetry",
    Callback = function(state)
        if isSyncingUI then return end
        applySingleFFlag("FFlagDebugDisableTelemetryV2Counter", state)
        applySingleFFlag("FFlagDebugDisableTelemetryV2Event", state)
        applySingleFFlag("FFlagDebugDisableTelemetryV2Stat", state)
        refreshJsonViewer()
        refreshStatus()
    end,
})

NetworkTab:Section({ Title = "Custom FastFlag Builder & Inspector" })

local customFlagName = ""
local customFlagValue = ""

NetworkTab:Input({
    Title = "FastFlag Name",
    Placeholder = "e.g. DFIntTaskSchedulerTargetFps",
    Callback = function(txt) customFlagName = txt:gsub("^%s+", ""):gsub("%s+$", "") end,
})

NetworkTab:Input({
    Title = "FastFlag Value",
    Placeholder = "e.g. 240, True, False, or string",
    Callback = function(txt) customFlagValue = txt:gsub("^%s+", ""):gsub("%s+$", "") end,
})

NetworkTab:Button({
    Title = "Apply Custom Flag",
    Icon = "plus",
    Callback = function()
        if customFlagName == "" then
            WindUI:Notify({ Title = "Error", Content = "Enter a FastFlag name.", Duration = 3 })
            return
        end
        local parsed = customFlagValue
        if customFlagValue:lower() == "true" then parsed = true
        elseif customFlagValue:lower() == "false" then parsed = false
        elseif tonumber(customFlagValue) ~= nil then parsed = tonumber(customFlagValue) end

        applySingleFFlag(customFlagName, parsed)
        applyLiveSideEffectsFromFlags()
        refreshJsonViewer()
        refreshStatus()
        WindUI:Notify({ Title = "Flag Applied", Content = customFlagName .. " = " .. tostring(parsed), Icon = "check", Duration = 3 })
    end,
})

NetworkTab:Button({
    Title = "Remove Custom Flag",
    Icon = "trash-2",
    Callback = function()
        if customFlagName == "" or ActiveFlags[customFlagName] == nil then
            WindUI:Notify({ Title = "Not Found", Content = "Flag is not in ActiveFlags.", Duration = 3 })
            return
        end
        ActiveFlags[customFlagName] = nil
        if autoSaveEnabled then saveClientAppSettings() end
        refreshJsonViewer()
        refreshStatus()
        WindUI:Notify({ Title = "Flag Removed", Content = "Removed " .. customFlagName, Duration = 3 })
    end,
})

NetworkTab:Button({
    Title = "Inspect Live Engine Value (getfflag)",
    Icon = "search",
    Callback = function()
        if customFlagName == "" then
            WindUI:Notify({ Title = "Error", Content = "Enter a FastFlag name first.", Duration = 3 })
            return
        end
        if not hasGetFFlag then
            WindUI:Notify({ Title = "Unavailable", Content = "getfflag() not supported.", Duration = 3 })
            return
        end
        local ok, val = pcall(getfflag, stripFlagPrefix(customFlagName))
        if not ok then ok, val = pcall(getfflag, customFlagName) end
        WindUI:Notify({
            Title = "FFlag Inspector",
            Content = ok and string.format("%s = %s", customFlagName, tostring(val)) or "Flag not found in engine.",
            Duration = 4,
        })
    end,
})

---------------------------------------------------------------------
-- TAB 4: JSON & PROFILES (WindUI Code Block + Dynamic Profile Browser)
---------------------------------------------------------------------
JsonTab:Section({ Title = "Live ClientAppSettings.json" })

local okCode, codeEl = pcall(function()
    return JsonTab:Code({
        Title = "ClientAppSettings.json (Read-Only)",
        Code = encodePrettyJSON(ActiveFlags),
    })
end)

if okCode and codeEl then
    UIControls.JsonViewer = codeEl
else
    UIControls.JsonViewer = JsonTab:Paragraph({
        Title = "ClientAppSettings.json",
        Desc = encodePrettyJSON(ActiveFlags),
    })
end

JsonTab:Toggle({
    Title = "Auto-Save ClientAppSettings.json",
    Desc = "Automatically writes JSON to disk whenever you change a flag or preset",
    Value = false,
    Flag = "AutoSaveJSON",
    Callback = function(state) autoSaveEnabled = state end,
})

local jsonReplaceMode = false
JsonTab:Toggle({
    Title = "Replace Active Flags on File Import",
    Desc = "OFF = Merge into current flags | ON = Replace all flags",
    Value = false,
    Callback = function(state) jsonReplaceMode = state end,
})

JsonTab:Button({
    Title = "Import from Bloxeystrap/import.json",
    Desc = "Reads JSON directly from file without a textbox",
    Icon = "download",
    Callback = function()
        if not hasFileIO then
            WindUI:Notify({ Title = "Unavailable", Content = "readfile() not supported.", Duration = 3 })
            return
        end
        ensureFolders()
        if not isfile(IMPORT_JSON_PATH) then
            writefile(IMPORT_JSON_PATH, '{\n  "DFIntTaskSchedulerTargetFps": 240,\n  "FFlagDisablePostFx": true\n}')
            WindUI:Notify({ Title = "Created import.json", Content = "Edit " .. IMPORT_JSON_PATH .. " then click Import again.", Duration = 5 })
            return
        end
        local okRead, content = pcall(readfile, IMPORT_JSON_PATH)
        if not okRead then WindUI:Notify({ Title = "Read Error", Content = tostring(content), Duration = 4 }) return end
        local okDecode, decoded = pcall(HttpService.JSONDecode, HttpService, content)
        if not okDecode or type(decoded) ~= "table" then
            WindUI:Notify({ Title = "JSON Error", Content = "Invalid JSON in " .. IMPORT_JSON_PATH, Icon = "alert-triangle", Duration = 4 })
            return
        end
        local count = applyFlagTable(decoded, jsonReplaceMode)
        saveClientAppSettings()
        refreshStatus()
        WindUI:Notify({ Title = "JSON Applied", Content = string.format("Applied %d FastFlags.", count), Icon = "check", Duration = 4 })
    end,
})

JsonTab:Button({
    Title = "Save to ClientAppSettings.json",
    Icon = "save",
    Callback = function()
        local ok, info = saveClientAppSettings()
        WindUI:Notify({
            Title = ok and "Saved JSON" or "Save Failed",
            Content = ok and ("Saved to " .. info) or info,
            Icon = ok and "check" or "alert-triangle",
            Duration = 4,
        })
    end,
})

JsonTab:Button({
    Title = "Copy Formatted JSON to Clipboard",
    Icon = "copy",
    Callback = function()
        local jsonStr = encodePrettyJSON(ActiveFlags)
        if hasClipboard then
            setclipboard(jsonStr)
            WindUI:Notify({ Title = "Copied", Content = "ClientAppSettings.json copied.", Icon = "copy", Duration = 3 })
        else
            print("[Bloxeystrap JSON]\n" .. jsonStr)
            WindUI:Notify({ Title = "Console Output", Content = "Printed JSON to F9 console.", Duration = 4 })
        end
    end,
})

JsonTab:Button({
    Title = "Copy Flags as Lua setfflag() Script",
    Desc = "Exports active FastFlags as a standalone copyable Lua snippet",
    Icon = "code",
    Callback = function()
        local snippet = encodeSetFFlagLua()
        if hasClipboard then
            setclipboard(snippet)
            WindUI:Notify({ Title = "Copied Lua Export", Content = "setfflag() script copied to clipboard.", Duration = 3 })
        else
            print(snippet)
            WindUI:Notify({ Title = "Console Output", Content = "Printed Lua export to F9 console.", Duration = 4 })
        end
    end,
})

JsonTab:Section({ Title = "Saved Profiles Manager" })

local function getSavedProfiles()
    local list = {}
    if hasListFiles and hasFolders and isfolder(PROFILES_FOLDER) then
        local ok, files = pcall(listfiles, PROFILES_FOLDER)
        if ok and files then
            for _, f in ipairs(files) do
                local name = f:match("([^/\\]+)%.json$")
                if name then table.insert(list, name) end
            end
        end
    end
    table.sort(list)
    if #list == 0 then table.insert(list, "(none)") end
    return list
end

local profileName = "competitive"
local selectedSavedProfile = getSavedProfiles()[1]

JsonTab:Input({
    Title = "New Profile Name",
    Placeholder = "competitive",
    Callback = function(txt)
        local cleaned = sanitizeFileName(txt)
        if cleaned ~= "" then profileName = cleaned end
    end,
})

local ProfileDropdown = JsonTab:Dropdown({
    Title = "Select Saved Profile",
    Values = getSavedProfiles(),
    Value = selectedSavedProfile,
    Callback = function(choice) selectedSavedProfile = choice end,
})

local function refreshProfileDropdown()
    local vals = getSavedProfiles()
    local found = false
    for _, v in ipairs(vals) do
        if v == selectedSavedProfile then found = true break end
    end
    if not found then
        selectedSavedProfile = vals[1]
    end
    pcall(function()
        if type(ProfileDropdown.Refresh) == "function" then
            ProfileDropdown:Refresh(vals)
        end
        if type(ProfileDropdown.Select) == "function" then
            ProfileDropdown:Select(selectedSavedProfile)
        end
    end)
end

JsonTab:Button({
    Title = "Save Current Flags as Profile",
    Icon = "folder-plus",
    Callback = function()
        if not hasFileIO then
            WindUI:Notify({ Title = "Unavailable", Content = "writefile() not supported.", Duration = 3 })
            return
        end
        ensureFolders()
        local safeName = sanitizeFileName(profileName)
        local path = string.format("%s/%s.json", PROFILES_FOLDER, safeName)
        local ok, err = pcall(writefile, path, encodePrettyJSON(ActiveFlags))
        if ok then
            selectedSavedProfile = safeName
            refreshProfileDropdown()
            WindUI:Notify({ Title = "Profile Saved", Content = path, Icon = "check", Duration = 3 })
        else
            WindUI:Notify({ Title = "Save Error", Content = tostring(err), Duration = 3 })
        end
    end,
})

JsonTab:Button({
    Title = "Load Selected Profile",
    Icon = "folder-open",
    Callback = function()
        if not hasFileIO or selectedSavedProfile == "(none)" then
            WindUI:Notify({ Title = "No Profile", Content = "Select a valid saved profile.", Duration = 3 })
            return
        end
        local path = string.format("%s/%s.json", PROFILES_FOLDER, selectedSavedProfile)
        if not isfile(path) then
            WindUI:Notify({ Title = "Not Found", Content = "Profile missing: " .. selectedSavedProfile, Duration = 3 })
            return
        end
        local ok, decoded = pcall(HttpService.JSONDecode, HttpService, readfile(path))
        if ok and type(decoded) == "table" then
            local count = applyFlagTable(decoded, true)
            refreshStatus()
            WindUI:Notify({ Title = "Profile Loaded", Content = string.format("Loaded %d flags.", count), Icon = "check", Duration = 3 })
        else
            WindUI:Notify({ Title = "JSON Error", Content = "Corrupt JSON in profile.", Duration = 3 })
        end
    end,
})

JsonTab:Button({
    Title = "Set Selected Profile as Auto-Load",
    Desc = "Automatically loads this profile whenever Bloxeystrap starts",
    Icon = "star",
    Callback = function()
        if not hasFileIO or selectedSavedProfile == "(none)" then return end
        pcall(writefile, AUTOLOAD_PATH, selectedSavedProfile)
        refreshStatus()
        WindUI:Notify({ Title = "Auto-Load Set", Content = selectedSavedProfile .. " will load on startup.", Icon = "check", Duration = 3 })
    end,
})

JsonTab:Button({
    Title = "Clear Auto-Load Profile",
    Icon = "x-circle",
    Callback = function()
        if hasDelFile and isfile(AUTOLOAD_PATH) then
            pcall(delfile, AUTOLOAD_PATH)
        elseif hasFileIO then
            pcall(writefile, AUTOLOAD_PATH, "")
        end
        refreshStatus()
        WindUI:Notify({ Title = "Auto-Load Cleared", Content = "Startup will use ClientAppSettings.json.", Duration = 3 })
    end,
})

JsonTab:Button({
    Title = "Delete Selected Profile",
    Icon = "trash-2",
    Callback = function()
        if not hasDelFile or selectedSavedProfile == "(none)" then
            WindUI:Notify({ Title = "Unavailable", Content = "Cannot delete profile.", Duration = 3 })
            return
        end
        local path = string.format("%s/%s.json", PROFILES_FOLDER, selectedSavedProfile)
        if isfile(path) then
            local deletedName = selectedSavedProfile
            pcall(delfile, path)
            refreshProfileDropdown()
            WindUI:Notify({ Title = "Deleted", Content = "Deleted " .. deletedName, Duration = 3 })
        end
    end,
})

---------------------------------------------------------------------
-- TAB 5: CAMERA, LIGHTING & AUDIO (RenderPriority.Last enforced)
---------------------------------------------------------------------
WorldTab:Section({ Title = "Camera Enhancements" })

local targetFOV = VisualCache.OrigFOV

WorldTab:Slider({
    Title = "Field of View (FOV)",
    Step = 1,
    Value = { Min = 40, Max = 120, Default = math.clamp(math.round(VisualCache.OrigFOV), 40, 120) },
    Callback = function(val)
        targetFOV = val
        if Workspace.CurrentCamera then
            Workspace.CurrentCamera.FieldOfView = val
        end
    end,
})

WorldTab:Toggle({
    Title = "Lock Custom FOV (Priority: Last)",
    Desc = "Runs after game camera scripts using BindToRenderStep",
    Value = false,
    Flag = "LockFOV",
    Callback = function(state)
        safeUnbind(BIND_NAMES.FOV)
        if state then
            RunService:BindToRenderStep(BIND_NAMES.FOV, Enum.RenderPriority.Last.Value, function()
                local cam = Workspace.CurrentCamera
                if cam and cam.FieldOfView ~= targetFOV then
                    cam.FieldOfView = targetFOV
                end
            end)
        end
    end,
})

local infZoomCharConn = nil
local infZoomEnabled = false

local function enforceInfiniteZoom()
    if not LocalPlayer then return end
    pcall(function()
        LocalPlayer.CameraMaxZoomDistance = math.huge
        LocalPlayer.DevCameraOcclusionMode = Enum.DevCameraOcclusionMode.Invisicam
    end)
end

WorldTab:Toggle({
    Title = "Infinite Zoom & Invisicam (Priority: Last)",
    Desc = "Enforces math.huge zoom distance after game camera scripts & on respawn",
    Value = false,
    Flag = "InfiniteZoom",
    Callback = function(state)
        infZoomEnabled = state
        safeUnbind(BIND_NAMES.InfZoom)
        if infZoomCharConn then infZoomCharConn:Disconnect() infZoomCharConn = nil end

        if state and LocalPlayer then
            VisualCache.OrigMaxZoom = LocalPlayer.CameraMaxZoomDistance
            VisualCache.OrigOcclusionMode = LocalPlayer.DevCameraOcclusionMode
            enforceInfiniteZoom()
            RunService:BindToRenderStep(BIND_NAMES.InfZoom, Enum.RenderPriority.Last.Value, function()
                if infZoomEnabled and LocalPlayer then
                    if LocalPlayer.CameraMaxZoomDistance ~= math.huge then
                        LocalPlayer.CameraMaxZoomDistance = math.huge
                    end
                    if LocalPlayer.DevCameraOcclusionMode ~= Enum.DevCameraOcclusionMode.Invisicam then
                        LocalPlayer.DevCameraOcclusionMode = Enum.DevCameraOcclusionMode.Invisicam
                    end
                end
            end)
            infZoomCharConn = LocalPlayer.CharacterAdded:Connect(function()
                task.wait(0.25)
                if infZoomEnabled then enforceInfiniteZoom() end
            end)
        elseif LocalPlayer then
            pcall(function()
                LocalPlayer.CameraMaxZoomDistance = VisualCache.OrigMaxZoom or 128
                LocalPlayer.DevCameraOcclusionMode = VisualCache.OrigOcclusionMode or Enum.DevCameraOcclusionMode.Zoom
            end)
        end
    end,
})

WorldTab:Toggle({
    Title = "Force Enable Shift-Lock (Priority: Last)",
    Desc = "Unlocks the Shift-Lock option in games that disable DevEnableMouseLock",
    Value = false,
    Flag = "ForceShiftLock",
    Callback = function(state)
        safeUnbind(BIND_NAMES.ShiftLock)
        if state and LocalPlayer then
            VisualCache.OrigMouseLock = LocalPlayer.DevEnableMouseLock
            LocalPlayer.DevEnableMouseLock = true
            RunService:BindToRenderStep(BIND_NAMES.ShiftLock, Enum.RenderPriority.Last.Value, function()
                if LocalPlayer and not LocalPlayer.DevEnableMouseLock then
                    LocalPlayer.DevEnableMouseLock = true
                end
            end)
        elseif LocalPlayer then
            LocalPlayer.DevEnableMouseLock = VisualCache.OrigMouseLock
        end
    end,
})

WorldTab:Section({ Title = "World Lighting & Audio" })

local fullbrightActive = false
local fbAtmosphereBackup = {}

WorldTab:Toggle({
    Title = "Fullbright & No Fog (Enforced)",
    Desc = "Locks Brightness, Ambient, FogStart/End & clears Atmosphere haze",
    Value = false,
    Flag = "Fullbright",
    Callback = function(state)
        fullbrightActive = state
        safeUnbind(BIND_NAMES.Fullbright)
        if state then
            VisualCache.OrigFogStart = Lighting.FogStart
            VisualCache.OrigFogEnd = Lighting.FogEnd
            VisualCache.OrigBrightness = Lighting.Brightness
            VisualCache.OrigAmbient = Lighting.Ambient
            VisualCache.OrigOutdoorAmbient = Lighting.OutdoorAmbient
            table.clear(fbAtmosphereBackup)
            for _, fx in ipairs(Lighting:GetChildren()) do
                if fx:IsA("Atmosphere") then
                    fbAtmosphereBackup[fx] = { Density = fx.Density, Haze = fx.Haze }
                    fx.Density = 0
                    fx.Haze = 0
                end
            end
            RunService:BindToRenderStep(BIND_NAMES.Fullbright, Enum.RenderPriority.Last.Value, function()
                if not fullbrightActive then return end
                Lighting.FogStart = 1e6
                Lighting.FogEnd = 1e6
                Lighting.Brightness = 2.5
                Lighting.Ambient = Color3.new(1, 1, 1)
                Lighting.OutdoorAmbient = Color3.new(1, 1, 1)
                Lighting.GlobalShadows = false
            end)
        else
            Lighting.FogStart = VisualCache.OrigFogStart
            Lighting.FogEnd = VisualCache.OrigFogEnd
            Lighting.Brightness = VisualCache.OrigBrightness
            Lighting.Ambient = VisualCache.OrigAmbient
            Lighting.OutdoorAmbient = VisualCache.OrigOutdoorAmbient
            Lighting.GlobalShadows = VisualCache.OrigGlobalShadows
            for fx, saved in pairs(fbAtmosphereBackup) do
                if fx and fx.Parent then
                    pcall(function()
                        fx.Density = saved.Density
                        fx.Haze = saved.Haze
                    end)
                end
            end
            table.clear(fbAtmosphereBackup)
        end
    end,
})

local lockedClockTime = Lighting.ClockTime

WorldTab:Slider({
    Title = "Time of Day (ClockTime)",
    Step = 0.5,
    Value = { Min = 0, Max = 24, Default = math.floor(Lighting.ClockTime) },
    Callback = function(val)
        lockedClockTime = val
        Lighting.ClockTime = val
    end,
})

WorldTab:Toggle({
    Title = "Lock Time of Day (Priority: Last)",
    Desc = "Stops day/night cycles from overriding your ClockTime",
    Value = false,
    Flag = "LockTime",
    Callback = function(state)
        safeUnbind(BIND_NAMES.TimeLock)
        if state then
            RunService:BindToRenderStep(BIND_NAMES.TimeLock, Enum.RenderPriority.Last.Value, function()
                if Lighting.ClockTime ~= lockedClockTime then
                    Lighting.ClockTime = lockedClockTime
                end
            end)
        end
    end,
})

WorldTab:Colorpicker({
    Title = "Ambient Lighting Tint",
    Default = Lighting.Ambient,
    Callback = function(color)
        if not fullbrightActive then
            Lighting.Ambient = color
        else
            VisualCache.OrigAmbient = color
        end
    end,
})

local initialVolume = 50
pcall(function()
    initialVolume = math.clamp(math.round(UserSettings():GetService("UserGameSettings").MasterVolume * 100), 0, 100)
end)

WorldTab:Slider({
    Title = "Master Volume (%)",
    Step = 5,
    Value = { Min = 0, Max = 100, Default = initialVolume },
    Callback = function(val)
        pcall(function()
            UserSettings():GetService("UserGameSettings").MasterVolume = val / 100
        end)
    end,
})

---------------------------------------------------------------------
-- TAB 6: SERVER & MODS
---------------------------------------------------------------------
UtilitiesTab:Section({ Title = "Client Protection & AFK Saver" })

local antiAfkConn = nil
UtilitiesTab:Toggle({
    Title = "Anti-AFK",
    Desc = "Prevents idle kick after 20 minutes",
    Value = false,
    Flag = "AntiAFK",
    Callback = function(state)
        if antiAfkConn then antiAfkConn:Disconnect() antiAfkConn = nil end
        if state and LocalPlayer then
            antiAfkConn = LocalPlayer.Idled:Connect(function()
                pcall(function()
                    VirtualUser:CaptureController()
                    VirtualUser:ClickButton2(Vector2.new())
                end)
            end)
        end
    end,
})

UtilitiesTab:Toggle({
    Title = "Disable 3D Rendering (AFK GPU Saver)",
    Desc = "Pauses 3D world rendering to save GPU/battery while AFK",
    Value = false,
    Flag = "Disable3DRender",
    Callback = function(state)
        pcall(function()
            RunService:Set3dRenderingEnabled(not state)
        end)
    end,
})

local autoReconnectConn = nil
UtilitiesTab:Toggle({
    Title = "Auto-Reconnect on Disconnect",
    Desc = "Automatically rejoins if a connection error prompt appears",
    Value = false,
    Flag = "AutoReconnect",
    Callback = function(state)
        if autoReconnectConn then autoReconnectConn:Disconnect() autoReconnectConn = nil end
        if state then
            autoReconnectConn = GuiService.ErrorMessageChanged:Connect(function(msg)
                if msg and msg ~= "" then
                    task.wait(2)
                    pcall(function()
                        TeleportService:Teleport(game.PlaceId, LocalPlayer)
                    end)
                end
            end)
        end
    end,
})

UtilitiesTab:Section({ Title = "CoreGui Clutter Toggles" })

UtilitiesTab:Toggle({
    Title = "Hide Chat",
    Value = false,
    Callback = function(state)
        pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Chat, not state) end)
    end,
})

UtilitiesTab:Toggle({
    Title = "Hide Player List",
    Value = false,
    Callback = function(state)
        pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, not state) end)
    end,
})

UtilitiesTab:Toggle({
    Title = "Hide Backpack",
    Value = false,
    Callback = function(state)
        pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, not state) end)
    end,
})

UtilitiesTab:Section({ Title = "Character & Server Navigation" })

UtilitiesTab:Button({
    Title = "Reset Character (Respawn)",
    Icon = "user-x",
    Callback = function()
        pcall(function()
            local char = LocalPlayer and LocalPlayer.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            if hum then hum.Health = 0 end
        end)
    end,
})

UtilitiesTab:Button({
    Title = "Rejoin Current Server",
    Icon = "refresh-cw",
    Callback = function()
        if #Players:GetPlayers() <= 1 then
            LocalPlayer:Kick("\nRejoining via Bloxeystrap...")
            task.wait()
            TeleportService:Teleport(game.PlaceId, LocalPlayer)
        else
            TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer)
        end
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
                    TeleportService:TeleportToPlaceInstance(game.PlaceId, srv.id, LocalPlayer)
                    return
                end
            end
        end
        WindUI:Notify({ Title = "Server Hop", Content = "No low-population server found.", Duration = 3 })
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
                TeleportService:TeleportToPlaceInstance(game.PlaceId, pick, LocalPlayer)
                return
            end
        end
        WindUI:Notify({ Title = "Server Hop", Content = "No alternative server found.", Duration = 3 })
    end,
})

UtilitiesTab:Button({
    Title = "Copy Server Join Script",
    Icon = "copy",
    Callback = function()
        local joinScript = string.format(
            'game:GetService("TeleportService"):TeleportToPlaceInstance(%d, "%s", game.Players.LocalPlayer)',
            game.PlaceId,
            game.JobId
        )
        if hasClipboard then
            setclipboard(joinScript)
            WindUI:Notify({ Title = "Copied", Content = "Join script copied to clipboard.", Duration = 3 })
        else
            print("[Bloxeystrap Join Script]", joinScript)
            WindUI:Notify({ Title = "Console", Content = "Join script printed to F9 console.", Duration = 3 })
        end
    end,
})

---------------------------------------------------------------------
-- TAB 7: SETTINGS & CLEAN UNLOAD
---------------------------------------------------------------------
SettingsTab:Section({ Title = "Appearance & Keybind" })

SettingsTab:Dropdown({
    Title = "WindUI Theme",
    Values = { "BloxeyOrange", "Dark", "Light" },
    Value = "BloxeyOrange",
    Callback = function(theme)
        pcall(function() WindUI:SetTheme(theme) end)
    end,
})

pcall(function()
    SettingsTab:Keybind({
        Title = "Toggle UI Keybind",
        Desc = "Press this key to show/hide Bloxeystrap",
        Value = "RightShift",
        Callback = function(keyName)
            local ok, keyCode = pcall(function() return Enum.KeyCode[keyName] end)
            if ok and keyCode and type(Window.SetToggleKey) == "function" then
                activeToggleKey = keyCode
                Window:SetToggleKey(keyCode)
            end
        end,
    })
end)

SettingsTab:Section({ Title = "WindUI Config Manager" })

local ConfigManager = Window.ConfigManager
local BloxeyConfig = nil
pcall(function()
    if ConfigManager then
        BloxeyConfig = ConfigManager:CreateConfig("bloxeystrap_v4")
    end
end)

SettingsTab:Button({
    Title = "Save UI Config",
    Icon = "save",
    Callback = function()
        local ok = BloxeyConfig and pcall(function() BloxeyConfig:Save() end)
        WindUI:Notify({
            Title = ok and "Saved" or "Unavailable",
            Content = ok and "Bloxeystrap UI config saved." or "ConfigManager unavailable.",
            Duration = 3,
        })
    end,
})

SettingsTab:Button({
    Title = "Load UI Config",
    Icon = "upload",
    Callback = function()
        local ok = BloxeyConfig and pcall(function() BloxeyConfig:Load() end)
        WindUI:Notify({
            Title = ok and "Loaded" or "Unavailable",
            Content = ok and "Bloxeystrap UI config restored." or "ConfigManager unavailable.",
            Duration = 3,
        })
    end,
})

SettingsTab:Section({ Title = "Unload" })

SettingsTab:Button({
    Title = "Unload Bloxeystrap & Restore All",
    Desc = "Disconnects every loop, restores visuals/camera/CoreGui, and closes the UI",
    Icon = "power",
    Callback = function()
        for _, name in pairs(BIND_NAMES) do
            safeUnbind(name)
        end
        if antiAfkConn then antiAfkConn:Disconnect() antiAfkConn = nil end
        if autoReconnectConn then autoReconnectConn:Disconnect() autoReconnectConn = nil end
        if infZoomCharConn then infZoomCharConn:Disconnect() infZoomCharConn = nil end
        for _, conn in ipairs(Connections) do
            pcall(function() conn:Disconnect() end)
        end
        table.clear(Connections)

        setPerfHud(false)
        setLivePotatoMode(false)
        setGraySkyLive(false)
        pcall(function() RunService:Set3dRenderingEnabled(true) end)
        pcall(function()
            StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Chat, true)
            StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.PlayerList, true)
            StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.Backpack, true)
        end)
        if LocalPlayer then
            pcall(function()
                LocalPlayer.CameraMaxZoomDistance = VisualCache.OrigMaxZoom or 128
                LocalPlayer.DevCameraOcclusionMode = VisualCache.OrigOcclusionMode or Enum.DevCameraOcclusionMode.Zoom
                LocalPlayer.DevEnableMouseLock = VisualCache.OrigMouseLock
            end)
        end
        Lighting.FogStart = VisualCache.OrigFogStart
        Lighting.FogEnd = VisualCache.OrigFogEnd
        Lighting.Brightness = VisualCache.OrigBrightness
        Lighting.Ambient = VisualCache.OrigAmbient
        Lighting.OutdoorAmbient = VisualCache.OrigOutdoorAmbient
        Lighting.GlobalShadows = VisualCache.OrigGlobalShadows

        pcall(function()
            if type(Window.Destroy) == "function" then
                Window:Destroy()
            end
        end)
    end,
})

Loader.SetStatus("Launching interface...", 0.94)
task.wait(0.2)
Loader.Finish()

HomeTab:Select()
WindUI:Notify({
    Title = "Bloxeystrap v4.0",
    Content = string.format("Loaded with %d FastFlags.", getFlagCount()),
    Icon = "zap",
    Duration = 4,
})
