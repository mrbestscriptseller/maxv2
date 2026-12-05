--[[
	Max v2
	Version: 2.0.0
	Build: 2026-12-05

	Purpose:
		Mobile-first Blox Fruits automation hub for Android executors
		(Delta, Fluxus, Hydrogen, Codex, Wave, AWP, Arceus X). One-thumb UI,
		purple/white premium theme, fruit spawn hunter, gacha roller,
		duplicate-aware storage logic, quest/leveler to 700 and Second Sea,
		flight, fast attack, priority preemption, persistent config.

	Rules obeyed:
		- No external libraries, no local requires, no HTTP in this file.
		- Roblox API + feature-checked executor functions only, each with a fallback.
		- task.wait / task.spawn only. 60 FPS safe. Touch-only survivable.
--]]

---------------------------------------------------------------------------
-- BANNER: BUILD CONSTANTS
---------------------------------------------------------------------------
local VERSION = "2.0.0"
local BUILD = "b2026.12.05"
local TITLE = "Max v2"

local IS_TOUCH = false
do
	local ok, uis = pcall(function()
		return game:GetService("UserInputService")
	end)
	IS_TOUCH = ok and uis and uis.TouchEnabled == true
end

local ROW_H = IS_TOUCH and 48 or 44
local FONT = Enum.Font.GothamMedium
local FONT_B = Enum.Font.GothamBold

local C = {
	bg = Color3.fromRGB(0x1A, 0x0B, 0x2E),
	accent = Color3.fromRGB(0xA8, 0x55, 0xF7),
	accent2 = Color3.fromRGB(0xC0, 0x84, 0xFC),
	text = Color3.fromRGB(0xFF, 0xFF, 0xFF),
	trackOff = Color3.fromRGB(0x3B, 0x2A, 0x5A),
	sub = Color3.fromRGB(0xB9, 0xA8, 0xD8),
	line = Color3.fromRGB(0x3B, 0x2A, 0x5A),
}

---------------------------------------------------------------------------
-- BANNER: SERVICES (cloneref when available, raw otherwise)
---------------------------------------------------------------------------
local function getService(name)
	local raw
	local ok = pcall(function()
		raw = game:GetService(name)
	end)
	if not ok or not raw then
		return nil
	end
	if typeof(cloneref) == "function" then
		local ok2, clone = pcall(cloneref, raw)
		if ok2 and clone then
			return clone
		end
	end
	return raw
end

local Players = getService("Players")
local RunService = getService("RunService")
local TweenService = getService("TweenService")
local UIS = getService("UserInputService")
local ReplicatedStorage = getService("ReplicatedStorage")
local Workspace = getService("Workspace")
local Stats = getService("Stats")
local VirtualUser = getService("VirtualUser")
local Lighting = getService("Lighting")

local LP = Players and Players.LocalPlayer
if not LP then
	local t = 0
	repeat
		task.wait(0.1)
		t = t + 0.1
		LP = Players and Players.LocalPlayer
	until LP or t > 15
end

---------------------------------------------------------------------------
-- BANNER: COMPAT SHIMS
---------------------------------------------------------------------------
local function later(t, fn)
	task.spawn(function()
		task.wait(t)
		fn()
	end)
end

local function has(fn)
	return typeof(fn) == "function"
end

local CAN_WRITE = has(writefile) and has(readfile)
local CAN_FOLDER = has(makefolder) and has(isfolder)
local CAN_ISFILE = has(isfile)
local CAN_DEL = has(delfile)

-- UI parent chain, each pcall'd
local function resolveGuiParent()
	local candidates = {}
	if has(gethui) then
		table.insert(candidates, function()
			return gethui()
		end)
	end
	if has(get_hidden_gui) then
		table.insert(candidates, function()
			return get_hidden_gui()
		end)
	end
	if LP then
		table.insert(candidates, function()
			return LP:WaitForChild("PlayerGui", 5)
		end)
	end
	table.insert(candidates, function()
		local cg = getService("CoreGui")
		if cg then
			local probe = Instance.new("Folder")
			probe.Name = "Maxv2Probe"
			probe.Parent = cg
			if probe.Parent then
				probe:Destroy()
				return cg
			end
		end
		return nil
	end)
	table.insert(candidates, function()
		return Workspace
	end)

	for _, fn in ipairs(candidates) do
		local ok, res = pcall(fn)
		if ok and res then
			return res
		end
	end
	return nil
end

-- clipboard chain
local function copyText(text)
	if has(setclipboard) then
		local ok = pcall(setclipboard, text)
		if ok then
			return true
		end
	end
	if has(toClipboard) then
		local ok = pcall(toClipboard, text)
		if ok then
			return true
		end
	end
	return false
end

---------------------------------------------------------------------------
-- BANNER: STATE + CONNECTION REGISTRY
---------------------------------------------------------------------------
local state = {
	running = true,
	open = true,
	tab = "Main",
	activeTask = nil,
	suspended = nil,
	held = {},
	lastHeldRefresh = 0,
	lastScan = 0,
	fruitCache = {},
	gachaInstance = nil,
	gachaLastRoll = 0,
	lastIsland = nil,
	moveLock = false,
	fps = 0,
	ping = 0,
	storageCap = 1,
	debounce = nil,
	savedPos = nil,
}

local conns = {}
local function addConn(conn)
	if conn then
		table.insert(conns, conn)
	end
	return conn
end

local function clearConns()
	for _, c in ipairs(conns) do
		pcall(function()
			c:Disconnect()
		end)
	end
	table.clear(conns)
end

local Notify -- forward declaration

---------------------------------------------------------------------------
-- BANNER: FRUIT TABLE
---------------------------------------------------------------------------
local FRUITS = {}
local function def(name, rank)
	FRUITS[name] = rank
end

-- Common
for _, n in ipairs({ "Rocket", "Spin", "Chop", "Spring", "Bomb", "Smoke", "Spike" }) do
	def(n, 1)
end
-- Uncommon
for _, n in ipairs({
	"Flame", "Falcon", "Ice", "Sand", "Dark", "Diamond", "Light", "Rubber", "Barrier", "Ghost",
}) do
	def(n, 2)
end
-- Rare
for _, n in ipairs({ "Magma", "Door", "Quake", "Buddha", "Love", "Spider", "Sound" }) do
	def(n, 3)
end
-- Legendary
for _, n in ipairs({ "Phoenix", "Portal", "Rumble", "Paw", "Gravity", "Dough" }) do
	def(n, 4)
end
-- Mythical
for _, n in ipairs({
	"Shadow", "Venom", "Control", "Spirit", "Dragon", "Leopard", "Kitsune", "Yeti", "Gas", "T-Rex",
}) do
	def(n, 5)
end

local RARITY_NAME = { "Common", "Uncommon", "Rare", "Legendary", "Mythical" }
local RARITY_COLOR = {
	Color3.fromRGB(0xB9, 0xA8, 0xD8),
	Color3.fromRGB(0xC0, 0x84, 0xFC),
	Color3.fromRGB(0xA8, 0x55, 0xF7),
	Color3.fromRGB(0x9B, 0x3F, 0xF0),
	Color3.fromRGB(0xE0, 0xC8, 0xFF),
}

local function fruitRank(name)
	for base, rank in pairs(FRUITS) do
		if name == base or name == base .. "-Fruit" or string.find(name, base, 1, true) then
			return rank, base
		end
	end
	return nil
end

---------------------------------------------------------------------------
-- BANNER: DEFAULT CONFIG
---------------------------------------------------------------------------
local DEFAULTS = {
	-- Main
	masterEnable = false,
	runOnExecute = false,
	antiAfk = true,
	safeMode = false,
	autoRejoin = true,
	-- Level
	autoQuest = true,
	flyWhileGrinding = true,
	fastAttack = true,
	autoEquipWeapon = true,
	autoHaki = true,
	autoSell = true,
	skipBosses = true,
	flySpeed = 250,
	combatRadius = 30,
	killDelay = 0.2,
	-- Fruit
	grabAll = true,
	minRarity = 1,
	scanInterval = 1.0,
	skipKnownDuplicates = true,
	-- Gacha
	autoGacha = true,
	rollOnlyIfStorageFree = true,
	beliFloor = 150000,
	-- Settings
	storageCapOverride = 1,
	toggleKey = "RightShift",
	-- UI
	windowPos = nil,
	openState = true,
	activeTab = "Main",
	lastIsland = nil,
	lastGachaRoll = 0,
}

local settings = {}
for k, v in pairs(DEFAULTS) do
	settings[k] = v
end

---------------------------------------------------------------------------
-- BANNER: CONFIG PERSISTENCE
---------------------------------------------------------------------------
local Config = {}
Config.memory = {}
Config.root = nil
Config.path = nil
Config.ready = false

local function resolveRoot()
	if not CAN_WRITE then
		return nil
	end
	if IS_TOUCH and CAN_FOLDER then
		local ok = pcall(makefolder, "/sdcard/Maxv2")
		if ok then
			local probe = "/sdcard/Maxv2/.probe"
			local wok = pcall(writefile, probe, "1")
			if wok then
				return "/sdcard/Maxv2/"
			end
		end
	end
	if CAN_FOLDER then
		local ok = pcall(makefolder, "Maxv2")
		if ok then
			return "Maxv2/"
		end
	end
	return ""
end

function Config.Setup()
	Config.root = resolveRoot()
	if Config.root == nil then
		Config.path = nil
		Config.ready = false
		return
	end
	Config.path = Config.root .. "Maxv2_Config.json"
	Config.ready = true
end

local function deepCopy(tbl)
	local out = {}
	for k, v in pairs(tbl) do
		if type(v) == "table" then
			out[k] = deepCopy(v)
		else
			out[k] = v
		end
	end
	return out
end

function Config.ApplyToRuntime(data)
	if type(data) ~= "table" then
		return
	end
	for k, default in pairs(DEFAULTS) do
		local v = data[k]
		if v ~= nil and type(v) == type(default) then
			settings[k] = v
		elseif v ~= nil and default == nil then
			settings[k] = v
		end
	end
	if type(settings.windowPos) == "table" and settings.windowPos.x and settings.windowPos.y then
		state.savedPos = UDim2.fromOffset(settings.windowPos.x, settings.windowPos.y)
	end
	if type(settings.activeTab) == "string" then
		state.tab = settings.activeTab
	end
	if type(settings.openState) == "boolean" then
		state.open = settings.openState
	end
	if type(settings.lastGachaRoll) == "number" then
		state.gachaLastRoll = settings.lastGachaRoll
	end
	if type(settings.lastIsland) == "string" then
		state.lastIsland = settings.lastIsland
	end
	if type(settings.storageCapOverride) == "number" and settings.storageCapOverride > 0 then
		state.storageCap = math.floor(settings.storageCapOverride)
	end
end

function Config.Load()
	if not Config.ready or not CAN_ISFILE then
		return false
	end
	local ok, exists = pcall(isfile, Config.path)
	if not ok or not exists then
		return false
	end
	local rok, body = pcall(readfile, Config.path)
	if not rok or type(body) ~= "string" or #body == 0 then
		return false
	end
	local decoded
	local dok, derr = pcall(function()
		decoded = game:GetService("HttpService"):JSONDecode(body)
	end)
	if not dok or type(decoded) ~= "table" then
		Config.WriteNow()
		return false
	end
	Config.ApplyToRuntime(decoded)
	return true
end

function Config.WriteNow()
	settings.windowPos = state.savedPos and { x = state.savedPos.X.Offset, y = state.savedPos.Y.Offset } or nil
	settings.activeTab = state.tab
	settings.openState = state.open
	settings.lastGachaRoll = state.gachaLastRoll
	settings.lastIsland = state.lastIsland

	local payload
	local ok = pcall(function()
		payload = game:GetService("HttpService"):JSONEncode(settings)
	end)
	if not ok or not payload then
		return false
	end

	if Config.ready and CAN_WRITE then
		local wok = pcall(writefile, Config.path, payload)
		if wok then
			return true
		end
	end
	Config.memory.payload = payload
	return false
end

function Config.QueueSave()
	if state.debounce then
		state.debounce = state.debounce + 1
		return
	end
	state.debounce = 1
	later(0.4, function()
		state.debounce = nil
		Config.WriteNow()
	end)
end

function Config.Reset()
	if Config.ready and CAN_DEL and Config.path then
		pcall(delfile, Config.path)
	end
	Config.memory = {}
	for k, v in pairs(DEFAULTS) do
		settings[k] = v
	end
	state.savedPos = nil
	state.gachaLastRoll = 0
	state.lastIsland = nil
	Config.WriteNow()
	if Notify then
		Notify.Push("Config reset to defaults", "warn")
	end
end

---------------------------------------------------------------------------
-- BANNER: NOTIFY (toasts)
---------------------------------------------------------------------------
local Notify = {}
Notify.host = nil
Notify.count = 0
Notify.MAX = 4

function Notify.SetHost(host)
	Notify.host = host
end

function Notify.Push(text, kind)
	if not Notify.host then
		return
	end
	if Notify.count >= Notify.MAX then
		return
	end
	Notify.count = Notify.count + 1

	local toast = Instance.new("Frame")
	toast.Size = UDim2.fromOffset(240, 44)
	toast.BackgroundColor3 = C.bg
	toast.BackgroundTransparency = 0.06
	toast.Position = UDim2.fromOffset(300, 0)
	toast.Parent = Notify.host

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = toast

	local stroke = Instance.new("UIStroke")
	stroke.Color = C.line
	stroke.Thickness = 1
	stroke.Parent = toast

	local bar = Instance.new("Frame")
	bar.Size = UDim2.new(0, 4, 1, -8)
	bar.Position = UDim2.fromOffset(2, 4)
	bar.BackgroundColor3 = (kind == "warn") and Color3.fromRGB(0xFF, 0xB4, 0x5C) or C.accent
	bar.BorderSizePixel = 0
	bar.Parent = toast
	local bc = Instance.new("UICorner")
	bc.CornerRadius = UDim.new(0, 2)
	bc.Parent = bar

	local label = Instance.new("TextLabel")
	label.Size = UDim2.new(1, -20, 1, 0)
	label.Position = UDim2.fromOffset(14, 0)
	label.BackgroundTransparency = 1
	label.Font = FONT
	label.TextSize = 13
	label.TextColor3 = C.text
	label.TextWrapped = true
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = tostring(text)
	label.Parent = toast

	TweenService:Create(toast, TweenInfo.new(0.18, Enum.EasingStyle.Quad), {
		Position = UDim2.fromOffset(0, 0),
	}):Play()

	later(3, function()
		TweenService:Create(toast, TweenInfo.new(0.18, Enum.EasingStyle.Quad), {
			Position = UDim2.fromOffset(300, 0),
			BackgroundTransparency = 1,
		}):Play()
		later(0.2, function()
			Notify.count = math.max(0, Notify.count - 1)
			pcall(function()
				toast:Destroy()
			end)
		end)
	end)
end

---------------------------------------------------------------------------
-- BANNER: SAFETY (remote gate, jitter, logging)
---------------------------------------------------------------------------
local Safety = {}
local lastRemote = {}
Safety.MIN = 0.35

function Safety.Invoke(key, fn, minGap)
	if state.moveLock and key ~= "gacha" then
		-- never fire while a movement write is in flight
		local t = 0
		while state.moveLock and t < 1.5 do
			task.wait(0.05)
			t = t + 0.05
		end
	end
	local now = os.clock()
	local gap = minGap or Safety.MIN
	if lastRemote[key] and now - lastRemote[key] < gap then
		task.wait(gap - (now - lastRemote[key]))
	end
	lastRemote[key] = os.clock()
	task.wait(math.random(4, 22) / 100)

	local ok, res = pcall(fn)
	if not ok then
		warn("[Maxv2] remote error on " .. tostring(key) .. ": " .. tostring(res))
		return nil
	end
	return res
end

function Safety.Log(msg)
	warn("[Maxv2] " .. tostring(msg))
end

local function guarded(fn, label)
	return function(...)
		local ok, err = pcall(fn, ...)
		if not ok then
			warn("[Maxv2] " .. tostring(label) .. " crashed: " .. tostring(err))
			pcall(function()
				Notify.Push(tostring(label) .. " error (see console)", "warn")
			end)
		end
	end
end

---------------------------------------------------------------------------
-- BANNER: REMOTES
---------------------------------------------------------------------------
local Remotes
pcall(function()
	Remotes = ReplicatedStorage:WaitForChild("Remotes", 15)
end)

local function CommF(...)
	if not Remotes then
		return nil
	end
	local remote = Remotes:FindFirstChild("CommF_")
	if not remote then
		return nil
	end
	return Safety.Invoke("commF", function()
		return remote:InvokeServer(...)
	end)
end

local function CommE(...)
	if not Remotes then
		return nil
	end
	local remote = Remotes:FindFirstChild("CommE_")
	if not remote then
		return nil
	end
	return Safety.Invoke("commE", function()
		return remote:InvokeServer(...)
	end, 0.5)
end

---------------------------------------------------------------------------
-- BANNER: DATA READERS
---------------------------------------------------------------------------
local function getData()
	local plr = LP
	if not plr then
		return nil
	end
	local d = plr:FindFirstChild("Data")
	return d
end

local function readValue(name, default)
	local d = getData()
	if not d then
		return default
	end
	local v = d:FindFirstChild(name)
	if v and (v:IsA("IntValue") or v:IsA("NumberValue") or v:IsA("StringValue")) then
		return v.Value
	end
	return default
end

local function level()
	return tonumber(readValue("Level", 0)) or 0
end

local function beli()
	return tonumber(readValue("Beli", 0)) or 0
end

---------------------------------------------------------------------------
-- BANNER: MOVEMENT LOCK (single global)
---------------------------------------------------------------------------
local function acquireMove()
	state.moveLock = true
end

local function releaseMove()
	state.moveLock = false
end

local function humanoid()
	local char = LP and LP.Character
	if not char then
		return nil, nil
	end
	return char:FindFirstChildOfClass("Humanoid"), char:FindFirstChild("HumanoidRootPart")
end

local function waitForChar(timeout)
	local t = 0
	while state.running do
		local h, hrp = humanoid()
		if h and hrp then
			return h, hrp
		end
		t = t + 0.1
		if t > (timeout or 15) then
			return nil, nil
		end
		task.wait(0.1)
	end
	return nil, nil
end

---------------------------------------------------------------------------
-- BANNER: UI COMPONENTS
---------------------------------------------------------------------------
local UI = {}
UI.gui = nil
UI.main = nil
UI.orb = nil
UI.watermark = nil
UI.canvas = {}
UI.tabButtons = {}
UI.toggleButtons = {}
UI.controls = {}

local function new(class, props, parent)
	local inst = Instance.new(class)
	for k, v in pairs(props) do
		if k ~= "Parent" then
			pcall(function()
				inst[k] = v
			end)
		end
	end
	if parent then
		inst.Parent = parent
	end
	return inst
end

local function corner(inst, r)
	local c = new("UICorner", { CornerRadius = UDim.new(0, r or 8) }, inst)
	return c
end

local function stroke(inst, color, thickness)
	local s = new("UIStroke", {
		Color = color or C.line,
		Thickness = thickness or 1,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, inst)
	return s
end

local function shadow(inst)
	local s = new("ImageLabel", {
		BackgroundTransparency = 1,
		Image = "rbxassetid://1316045217",
		ImageColor3 = Color3.fromRGB(0, 0, 0),
		ImageTransparency = 0.6,
		ScaleType = Enum.ScaleType.Slice,
		SliceCenter = Rect.new(10, 10, 118, 118),
		Size = UDim2.new(1, 20, 1, 20),
		Position = UDim2.fromOffset(-10, -10),
		ZIndex = -1,
	}, inst)
	return s
end

local function label(parent, text, size, color, bold, pos, sz)
	return new("TextLabel", {
		BackgroundTransparency = 1,
		Font = bold and FONT_B or FONT,
		TextSize = size,
		TextColor3 = color or C.text,
		Text = text,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = pos or UDim2.fromOffset(0, 0),
		Size = sz or UDim2.new(1, 0, 1, 0),
		Parent = parent,
	})
end

-- Section divider
local function divider(parent, text)
	local holder = new("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -12, 0, 28),
		Parent = parent,
	}, nil)
	local ln = new("Frame", {
		BackgroundColor3 = C.line,
		BackgroundTransparency = 0.4,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 1),
		Position = UDim2.fromOffset(0, 14),
		Parent = holder,
	}, nil)
	local t = label(holder, text, 11, C.accent2, true, UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 14))
	t.BackgroundColor3 = C.bg
	t.BackgroundTransparency = 1
	t.ZIndex = 2
	return holder
end

-- Row shell: title + grey sub + keybind chip + control slot
local function row(parent, title, desc, chip)
	local holder = new("Frame", {
		BackgroundColor3 = C.bg,
		BackgroundTransparency = 0.45,
		Size = UDim2.new(1, -12, 0, ROW_H),
		Parent = parent,
	}, nil)
	corner(holder, 8)
	stroke(holder, C.line, 1)

	local textCol = new("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -60, 1, 0),
		Position = UDim2.fromOffset(8, 0),
		Parent = holder,
	}, nil)

	local titleRow = new("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 16),
		Position = UDim2.fromOffset(0, IS_TOUCH and 7 or 5),
		Parent = textCol,
	}, nil)

	label(titleRow, title, 13, C.text, true, UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 16))

	if chip then
		local c = new("TextLabel", {
			BackgroundColor3 = C.trackOff,
			BackgroundTransparency = 0.2,
			Font = FONT,
			TextSize = 10,
			TextColor3 = C.accent2,
			Text = chip,
			Size = UDim2.fromOffset(#chip * 6 + 10, 14),
			Position = UDim2.new(1, -(#chip * 6 + 10), 0, 1),
			Parent = titleRow,
		}, nil)
		corner(c, 4)
	end

	label(textCol, desc or "", 10, C.sub, false, UDim2.fromOffset(0, IS_TOUCH and 25 or 21), UDim2.new(1, 0, 0, 14))

	local slot = new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -8, 0.5, 0),
		Size = UDim2.fromOffset(48, ROW_H - 10),
		Parent = holder,
	}, nil)

	return holder, slot
end

-- Toggle control
local function toggleControl(slot, key, onChange)
	local track = new("Frame", {
		BackgroundColor3 = settings[key] and C.accent or C.trackOff,
		Size = UDim2.fromOffset(44, 24),
		Position = UDim2.new(0.5, -22, 0.5, -12),
		Parent = slot,
	}, nil)
	corner(track, 12)
	stroke(track, C.accent2, 1)

	local knob = new("Frame", {
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		Size = UDim2.fromOffset(18, 18),
		Position = settings[key] and UDim2.fromOffset(23, 3) or UDim2.fromOffset(3, 3),
		Parent = track,
	}, nil)
	corner(knob, 9)

	local hit = new("TextButton", {
		BackgroundTransparency = 1,
		Text = "",
		Size = UDim2.new(1, 8, 1, 8),
		Position = UDim2.fromOffset(-4, -4),
		Parent = track,
	}, nil)

	local function paint(on)
		TweenService:Create(track, TweenInfo.new(0.18, Enum.EasingStyle.Quad), {
			BackgroundColor3 = on and C.accent or C.trackOff,
		}):Play()
		TweenService:Create(knob, TweenInfo.new(0.18, Enum.EasingStyle.Quad), {
			Position = on and UDim2.fromOffset(23, 3) or UDim2.fromOffset(3, 3),
		}):Play()
	end

	local function set(on)
		settings[key] = on
		paint(on)
		Config.QueueSave()
		if onChange then
			local ok, err = pcall(onChange, on)
			if not ok then
				Safety.Log(err)
			end
		end
	end

	hit.MouseButton1Click:Connect(function()
		set(not settings[key])
	end)

	UI.controls[key] = { Set = set, Paint = paint }
	return set
end

-- Slider control (full width, placed under a row)
local function sliderControl(parent, key, minV, maxV, suffix, onChange)
	local holder = new("Frame", {
		BackgroundColor3 = C.bg,
		BackgroundTransparency = 0.45,
		Size = UDim2.new(1, -12, 0, IS_TOUCH and 56 or 50),
		Parent = parent,
	}, nil)
	corner(holder, 8)
	stroke(holder, C.line, 1)

	label(holder, key, 13, C.text, true, UDim2.fromOffset(8, 6), UDim2.new(0.6, 0, 0, 16))
	local val = label(holder, tostring(settings[key]) .. (suffix or ""), 12, C.accent2, true,
		UDim2.new(0.6, 0, 0, 6), UDim2.new(0.4, -16, 0, 16))
	val.TextXAlignment = Enum.TextXAlignment.Right

	local trackBg = new("Frame", {
		BackgroundColor3 = C.trackOff,
		BorderSizePixel = 0,
		Size = UDim2.new(1, -24, 0, 6),
		Position = UDim2.new(0, 12, 0, 34),
		Parent = holder,
	}, nil)
	corner(trackBg, 3)

	local fill = new("Frame", {
		BackgroundColor3 = C.accent,
		BorderSizePixel = 0,
		Size = UDim2.fromScale(0, 1),
		Parent = trackBg,
	}, nil)
	corner(fill, 3)

	local knob = new("Frame", {
		BackgroundColor3 = Color3.fromRGB(255, 255, 255),
		Size = UDim2.fromOffset(16, 16),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0, 0.5),
		Parent = trackBg,
	}, nil)
	corner(knob, 8)
	stroke(knob, C.accent2, 1)

	local hit = new("TextButton", {
		BackgroundTransparency = 1,
		Text = "",
		Size = UDim2.new(1, 0, 0, IS_TOUCH and 34 or 26),
		Position = UDim2.new(0, 0, 0, 22),
		Parent = holder,
	}, nil)

	local dragging = false

	local function apply(px)
		local w = trackBg.AbsoluteSize.X
		if w <= 0 then
			return
		end
		local frac = math.clamp(px / w, 0, 1)
		local v = minV + (maxV - minV) * frac
		v = math.floor(v + 0.5)
		settings[key] = v
		fill.Size = UDim2.fromScale(frac, 1)
		knob.Position = UDim2.fromScale(frac, 0.5)
		val.Text = tostring(v) .. (suffix or "")
		if onChange then
			pcall(onChange, v)
		end
	end

	local function fromInput(pos)
		local rel = pos.X - trackBg.AbsolutePosition.X
		apply(rel)
	end

	hit.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			fromInput(input.Position)
		end
	end)
	hit.InputChanged:Connect(function(input)
		if dragging and input.UserInputType == Enum.UserInputType.Touch then
			fromInput(input.Position)
		end
	end)
	hit.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
			Config.QueueSave()
		end
	end)

	local function set(v)
		local frac = (v - minV) / (maxV - minV)
		fill.Size = UDim2.fromScale(frac, 1)
		knob.Position = UDim2.fromScale(frac, 0.5)
		val.Text = tostring(v) .. (suffix or "")
	end
	set(settings[key])
	UI.controls[key] = { Set = set }
	return holder
end

-- Dropdown control (popup list)
local function dropdownControl(slot, key, options, labelFn, onChange)
	local btn = new("TextButton", {
		BackgroundColor3 = C.trackOff,
		BackgroundTransparency = 0.2,
		Font = FONT,
		TextSize = 11,
		TextColor3 = C.text,
		Text = "",
		Size = UDim2.fromOffset(64, 24),
		Position = UDim2.new(0.5, -32, 0.5, -12),
		Parent = slot,
	}, nil)
	corner(btn, 6)
	stroke(btn, C.accent2, 1)

	local function paint()
		btn.Text = labelFn(settings[key]) .. " v"
	end
	paint()

	local popup
	btn.MouseButton1Click:Connect(function()
		if popup then
			popup:Destroy()
			popup = nil
			return
		end
		popup = new("Frame", {
			BackgroundColor3 = C.bg,
			BackgroundTransparency = 0.03,
			Size = UDim2.fromOffset(150, math.min(#options * 30 + 8, 190)),
			Position = UDim2.new(1, -150, 1, 4),
			ZIndex = 40,
			Parent = btn,
		}, nil)
		corner(popup, 8)
		stroke(popup, C.accent, 1)

		local scroll = new("ScrollingFrame", {
			BackgroundTransparency = 1,
			Size = UDim2.new(1, -8, 1, -8),
			Position = UDim2.fromOffset(4, 4),
			ScrollBarThickness = 3,
			ScrollBarImageColor3 = C.accent,
			CanvasSize = UDim2.new(0, 0, 0, #options * 30),
			ZIndex = 41,
			Parent = popup,
		}, nil)

		for i, opt in ipairs(options) do
			local ob = new("TextButton", {
				BackgroundColor3 = C.trackOff,
				BackgroundTransparency = 0.35,
				Font = FONT,
				TextSize = 12,
				TextColor3 = C.text,
				Text = labelFn(opt),
				Size = UDim2.new(1, -4, 0, 26),
				Position = UDim2.fromOffset(2, (i - 1) * 30),
				ZIndex = 42,
				Parent = scroll,
			}, nil)
			corner(ob, 6)
			ob.MouseButton1Click:Connect(function()
				settings[key] = opt
				paint()
				popup:Destroy()
				popup = nil
				Config.QueueSave()
				if onChange then
					pcall(onChange, opt)
				end
			end)
		end
	end)

	local function set(v)
		settings[key] = v
		paint()
	end
	UI.controls[key] = { Set = set }
	return btn
end

-- Button row
local function buttonRow(parent, title, desc, chip, onClick)
	local holder, slot = row(parent, title, desc, chip)
	local btn = new("TextButton", {
		BackgroundColor3 = C.accent,
		Font = FONT_B,
		TextSize = 11,
		TextColor3 = Color3.fromRGB(255, 255, 255),
		Text = "GO",
		Size = UDim2.fromOffset(48, 26),
		Position = UDim2.new(0.5, -24, 0.5, -13),
		Parent = slot,
	}, nil)
	corner(btn, 6)
	stroke(btn, C.accent2, 1)
	btn.MouseButton1Click:Connect(function()
		local ok, err = pcall(onClick)
		if not ok then
			Safety.Log(err)
		end
	end)
	return holder, btn
end

-- Text field row (numeric)
local function fieldRow(parent, title, desc, key, onChange)
	local holder, slot = row(parent, title, desc, "TAP")
	local box = new("TextBox", {
		BackgroundColor3 = C.trackOff,
		BackgroundTransparency = 0.2,
		Font = FONT,
		TextSize = 11,
		TextColor3 = C.text,
		Text = tostring(settings[key]),
		ClearTextOnFocus = false,
		Size = UDim2.fromOffset(56, 24),
		Position = UDim2.new(0.5, -28, 0.5, -12),
		Parent = slot,
	}, nil)
	corner(box, 6)
	stroke(box, C.accent2, 1)
	box.FocusLost:Connect(function()
		local n = tonumber(box.Text)
		if n then
			settings[key] = n
			Config.QueueSave()
			if onChange then
				pcall(onChange, n)
			end
		else
			box.Text = tostring(settings[key])
		end
	end)
	UI.controls[key] = {
		Set = function(v)
			settings[key] = v
			box.Text = tostring(v)
		end,
	}
	return holder
end

---------------------------------------------------------------------------
-- BANNER: UI BUILD
---------------------------------------------------------------------------
local TABS = { "Main", "Level 700", "Fruit Hunter", "Gacha", "Flight", "Attack", "Settings" }
local TAB_ICONS = { "M", "700", "F", "G", "Y", "A", "S" }

local function makeScroll(parent)
	return new("ScrollingFrame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, -8, 1, -8),
		Position = UDim2.fromOffset(4, 4),
		ScrollBarThickness = 4,
		ScrollBarImageColor3 = C.accent,
		CanvasSize = UDim2.new(0, 0, 0, 0),
		AutomaticCanvasSize = Enum.AutomaticSize.Y,
		ScrollingDirection = Enum.ScrollingDirection.Y,
		Parent = parent,
	}, nil)
end

local function buildTab(name, panel)
	local page = new("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 1, 0),
		Visible = false,
		Parent = panel,
	}, nil)
	local scroll = makeScroll(page)
	UI.canvas[name] = { page = page, scroll = scroll }
	return scroll
end

local function showTab(name)
	for tabName, entry in pairs(UI.canvas) do
		entry.page.Visible = (tabName == name)
	end
	for tabName, btn in pairs(UI.tabButtons) do
		if tabName == name then
			TweenService:Create(btn, TweenInfo.new(0.18), {
				BackgroundColor3 = C.accent,
				BackgroundTransparency = 0.15,
			}):Play()
		else
			TweenService:Create(btn, TweenInfo.new(0.18), {
				BackgroundColor3 = C.bg,
				BackgroundTransparency = 0.5,
			}):Play()
		end
	end
	state.tab = name
	Config.QueueSave()
end

function UI.Build()
	local parent = resolveGuiParent()
	if not parent then
		return false
	end

	local gui = new("ScreenGui", {
		Name = "Maxv2",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 999,
		Parent = parent,
	}, nil)
	UI.gui = gui

	-- watermark
	local wm = new("Frame", {
		BackgroundColor3 = C.bg,
		BackgroundTransparency = 0.15,
		Size = UDim2.fromOffset(160, 46),
		Position = UDim2.fromOffset(10, 10),
		Parent = gui,
	}, nil)
	corner(wm, 8)
	stroke(wm, C.accent, 1)
	shadow(wm)
	label(wm, TITLE .. "  " .. BUILD, 12, C.accent2, true, UDim2.fromOffset(8, 4), UDim2.new(1, -16, 0, 14))
	local fpsL = label(wm, "FPS 0", 10, C.sub, false, UDim2.fromOffset(8, 20), UDim2.new(0.5, -8, 0, 12))
	local pingL = label(wm, "PING 0", 10, C.sub, false, UDim2.new(0.5, 0, 0, 20), UDim2.new(0.5, -8, 0, 12))
	UI.watermark = { frame = wm, fps = fpsL, ping = pingL }

	-- toast host
	local host = new("Frame", {
		BackgroundTransparency = 1,
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -10, 1, -10),
		Size = UDim2.fromOffset(250, 220),
		Parent = gui,
	}, nil)
	new("UIListLayout", {
		SortOrder = Enum.SortOrder.LayoutOrder,
		VerticalAlignment = Enum.VerticalAlignment.Bottom,
		Padding = UDim.new(0, 6),
		Parent = host,
	}, nil)
	Notify.SetHost(host)

	-- main window
	local vp = Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize or Vector2.new(1280, 720)
	local W = math.min(400, math.floor(vp.X * 0.92))
	local H = math.min(360, math.floor(vp.Y * 0.78))

	local main = new("Frame", {
		BackgroundColor3 = C.bg,
		BackgroundTransparency = 0.18,
		Size = UDim2.fromOffset(W, H),
		Position = state.savedPos or UDim2.fromOffset(60, 80),
		Parent = gui,
	}, nil)
	corner(main, 8)
	stroke(main, C.accent, 1)
	shadow(main)
	main.Visible = state.open
	UI.main = main

	local railW = 56
	local panelW = math.min(320, W - railW - 12)

	-- header
	local header = new("Frame", {
		BackgroundColor3 = C.accent,
		BackgroundTransparency = 0.1,
		Size = UDim2.new(1, 0, 0, 34),
		Parent = main,
	}, nil)
	corner(header, 8)
	stroke(header, C.accent2, 1)
	local grad = new("UIGradient", {
		Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, C.accent),
			ColorSequenceKeypoint.new(1, C.accent2),
		}),
		Rotation = 15,
		Parent = header,
	}, nil)
	label(header, TITLE .. "   v" .. VERSION, 13, Color3.fromRGB(255, 255, 255), true,
		UDim2.fromOffset(10, 8), UDim2.new(1, -90, 0, 18))

	local closeBtn = new("TextButton", {
		BackgroundColor3 = C.bg,
		BackgroundTransparency = 0.2,
		Font = FONT_B,
		TextSize = 13,
		TextColor3 = C.text,
		Text = "X",
		Size = UDim2.fromOffset(24, 24),
		Position = UDim2.new(1, -30, 0, 5),
		Parent = header,
	}, nil)
	corner(closeBtn, 6)

	local minBtn = new("TextButton", {
		BackgroundColor3 = C.bg,
		BackgroundTransparency = 0.2,
		Font = FONT_B,
		TextSize = 13,
		TextColor3 = C.text,
		Text = "-",
		Size = UDim2.fromOffset(24, 24),
		Position = UDim2.new(1, -58, 0, 5),
		Parent = header,
	}, nil)
	corner(minBtn, 6)

	-- drag by header (touch + mouse)
	local dragging = false
	local dragStart, startPos
	header.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = main.Position
		end
	end)
	UIS.InputChanged:Connect(function(input)
		if not dragging then
			return
		end
		if input.UserInputType == Enum.UserInputType.MouseMovement
			or input.UserInputType == Enum.UserInputType.Touch then
			local delta = input.Position - dragStart
			main.Position = UDim2.fromOffset(startPos.X.Offset + delta.X, startPos.Y.Offset + delta.Y)
		end
	end)
	UIS.InputEnded:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch) then
			dragging = false
			state.savedPos = main.Position
			Config.QueueSave()
		end
	end)

	-- rail
	local rail = new("Frame", {
		BackgroundColor3 = C.bg,
		BackgroundTransparency = 0.55,
		Size = UDim2.new(0, railW, 1, -34),
		Position = UDim2.fromOffset(0, 34),
		Parent = main,
	}, nil)
	new("UIListLayout", {
		SortOrder = Enum.SortOrder.LayoutOrder,
		Padding = UDim.new(0, 4),
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		Parent = rail,
	}, nil)
	new("UIPadding", { PaddingTop = UDim.new(0, 6), Parent = rail }, nil)

	for i, tabName in ipairs(TABS) do
		local tb = new("TextButton", {
			BackgroundColor3 = C.bg,
			BackgroundTransparency = 0.5,
			Font = FONT_B,
			TextSize = 11,
			TextColor3 = C.text,
			Text = TAB_ICONS[i],
			Size = UDim2.fromOffset(40, 34),
			LayoutOrder = i,
			Parent = rail,
		}, nil)
		corner(tb, 8)
		local s = stroke(tb, C.line, 1)
		tb.MouseButton1Click:Connect(function()
			showTab(tabName)
		end)
		UI.tabButtons[tabName] = tb
		s.Name = "Stroke"
	end

	-- panel
	local panel = new("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(panelW, H - 34 - 20),
		Position = UDim2.fromOffset(railW + 6, 38),
		Parent = main,
	}, nil)

	for _, tabName in ipairs(TABS) do
		buildTab(tabName, panel)
	end

	-- footer
	local footer = new("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.new(1, 0, 0, 18),
		Position = UDim2.new(0, 0, 1, -18),
		Parent = main,
	}, nil)
	label(footer, TITLE .. " " .. BUILD .. "  |  " .. VERSION, 10, C.sub, false,
		UDim2.fromOffset(8, 2), UDim2.new(1, -16, 0, 14))

	-- close / minimize behaviour
	closeBtn.MouseButton1Click:Connect(function()
		UI.Hide()
	end)
	minBtn.MouseButton1Click:Connect(function()
		UI.Hide()
	end)

	-- fade + scale in
	main.Size = UDim2.fromOffset(W * 0.92, H * 0.92)
	main.BackgroundTransparency = 1
	TweenService:Create(main, TweenInfo.new(0.18, Enum.EasingStyle.Quad), {
		Size = UDim2.fromOffset(W, H),
		BackgroundTransparency = 0.18,
	}):Play()

	-- floating orb
	local orb = new("TextButton", {
		BackgroundColor3 = C.accent,
		Font = FONT_B,
		TextSize = 14,
		TextColor3 = Color3.fromRGB(255, 255, 255),
		Text = "MAX",
		Size = UDim2.fromOffset(56, 56),
		AnchorPoint = Vector2.new(1, 1),
		Position = UDim2.new(1, -18, 1, -90),
		Visible = not state.open,
		Parent = gui,
	}, nil)
	corner(orb, 28)
	stroke(orb, C.accent2, 1)
	shadow(orb)
	UI.orb = orb

	local orbDrag, orbStart, orbPos
	orb.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			orbDrag = true
			orbStart = input.Position
			orbPos = orb.Position
		end
	end)
	UIS.InputChanged:Connect(function(input)
		if orbDrag and (input.UserInputType == Enum.UserInputType.Touch
			or input.UserInputType == Enum.UserInputType.MouseMovement) then
			local d = input.Position - orbStart
			orb.Position = UDim2.new(orbPos.X.Scale, orbPos.X.Offset + d.X, orbPos.Y.Scale, orbPos.Y.Offset + d.Y)
		end
	end)
	UIS.InputEnded:Connect(function(input)
		if orbDrag and (input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch) then
			orbDrag = false
		end
	end)
	orb.MouseButton1Click:Connect(function()
		UI.Show()
	end)

	-- populate tabs
	UI.Populate()
	showTab(state.tab or "Main")
	return true
end

function UI.Show()
	if not UI.main then
		return
	end
	state.open = true
	UI.main.Visible = true
	if UI.orb then
		UI.orb.Visible = false
	end
	Config.QueueSave()
end

function UI.Hide()
	if not UI.main then
		return
	end
	state.open = false
	UI.main.Visible = false
	if UI.orb then
		UI.orb.Visible = true
	end
	Config.QueueSave()
	Config.WriteNow()
end

function UI.Toggle()
	if state.open then
		UI.Hide()
	else
		UI.Show()
	end
end

function UI.Destroy()
	if UI.gui then
		pcall(function()
			UI.gui:Destroy()
		end)
	end
	UI.gui = nil
	UI.main = nil
	UI.orb = nil
	UI.watermark = nil
	table.clear(UI.canvas)
	table.clear(UI.tabButtons)
	table.clear(UI.controls)
end

---------------------------------------------------------------------------
-- BANNER: MODULES — FLIGHT
---------------------------------------------------------------------------
local Flight = {}
local fPart, fAlignPos, fAlignOr, fAtt0, fAtt1
Flight.active = false
Flight.writing = false

function Flight.Start()
	if Flight.active then
		return
	end
	local h, hrp = waitForChar(10)
	if not h or not hrp then
		return
	end

	fPart = new("Part", {
		Name = "Maxv2Flight",
		Anchored = true,
		CanCollide = false,
		Massless = true,
		Transparency = 1,
		Size = Vector3.new(2, 2, 2),
		CFrame = hrp.CFrame,
		Parent = Workspace,
	}, nil)

	fAtt0 = new("Attachment", { Parent = fPart }, nil)
	fAtt1 = new("Attachment", { Parent = hrp }, nil)

	fAlignPos = new("AlignPosition", {
		Attachment0 = fAtt0,
		Attachment1 = fAtt1,
		Mode = Enum.PositionAlignmentMode.OneAttachment,
		MaxForce = 150000,
		Responsiveness = 28,
		ApplyAtCenterOfMass = true,
		Parent = fPart,
	}, nil)
	fAlignOr = new("AlignOrientation", {
		Attachment0 = fAtt0,
		Attachment1 = fAtt1,
		Mode = Enum.OrientationAlignmentMode.OneAttachment,
		MaxTorque = 150000,
		Responsiveness = 28,
		Parent = fPart,
	}, nil)

	h.PlatformStand = true
	Flight.active = true
	acquireMove()
end

function Flight.Stop()
	Flight.active = false
	if fAlignPos then
		pcall(function()
			fAlignPos:Destroy()
		end)
	end
	if fAlignOr then
		pcall(function()
			fAlignOr:Destroy()
		end)
	end
	if fPart then
		pcall(function()
			fPart:Destroy()
		end)
	end
	fPart, fAlignPos, fAlignOr, fAtt0, fAtt1 = nil, nil, nil, nil, nil

	local h = humanoid()
	if h then
		pcall(function()
			h.PlatformStand = false
			h.WalkSpeed = 16
		end)
	end
	local _, hrp = humanoid()
	if hrp then
		pcall(function()
			hrp.AssemblyLinearVelocity = Vector3.zero
		end)
	end
	releaseMove()
end

function Flight.IsRunning()
	return Flight.active
end

-- single step toward a world position, clamped
function Flight.Step(target, speed, dt)
	if not Flight.active or not fPart then
		return
	end
	speed = math.min(speed or settings.flySpeed, 300)
	local cur = fPart.CFrame.Position
	local dir = target - cur
	local dist = dir.Magnitude
	if dist < 0.4 then
		return
	end
	local stepDist = math.min(speed * dt, dist)
	local nextPos = cur + dir.Unit * stepDist
	Flight.writing = true
	fPart.CFrame = CFrame.new(nextPos)
	Flight.writing = false
end

-- blocking fly-to with vertical column handling
function Flight.GoTo(target, timeout)
	if not Flight.active then
		Flight.Start()
	end
	local t = 0
	local last = os.clock()
	while state.running and Flight.active do
		local now = os.clock()
		local dt = now - last
		last = now
		Flight.Step(target, settings.flySpeed, math.min(dt, 0.1))
		local _, hrp = humanoid()
		if hrp and (hrp.Position - target).Magnitude < 6 then
			return true
		end
		t = t + dt
		if t > (timeout or 45) then
			return false
		end
		task.wait()
	end
	return false
end

-- straight vertical column then horizontal (skylands / underwater)
function Flight.GoToColumn(target, timeout)
	local _, hrp = humanoid()
	if not hrp then
		return false
	end
	local mid = Vector3.new(hrp.Position.X, target.Y, hrp.Position.Z)
	if math.abs(target.Y - hrp.Position.Y) > 25 then
		Flight.GoTo(mid, timeout)
	end
	return Flight.GoTo(target, timeout)
end

---------------------------------------------------------------------------
-- BANNER: MODULES — COMBAT
---------------------------------------------------------------------------
local Combat = {}
Combat.active = false
Combat.swingDone = false

function Combat.Enemies(radius, mobName)
	local found = {}
	local _, hrp = humanoid()
	if not hrp then
		return found
	end
	local folder = Workspace:FindFirstChild("Enemies")
	if not folder then
		return found
	end
	for _, obj in ipairs(folder:GetChildren()) do
		local h = obj:FindFirstChildOfClass("Humanoid")
		local root = obj:FindFirstChild("HumanoidRootPart")
		if h and root and h.Health > 0 then
			local nameOk = (not mobName) or string.find(obj.Name, mobName, 1, true) ~= nil
			if nameOk then
				local d = (root.Position - hrp.Position).Magnitude
				if d <= radius then
					table.insert(found, { obj = obj, root = root, dist = d })
				end
			end
		end
	end
	table.sort(found, function(a, b)
		return a.dist < b.dist
	end)
	return found
end

function Combat.Swing()
	local char = LP and LP.Character
	if not char then
		return
	end
	local tool = char:FindFirstChildOfClass("Tool")
	if tool then
		pcall(function()
			tool:Activate()
		end)
		Combat.swingDone = true
	end
end

function Combat.EquipBest()
	local back = LP and LP:FindFirstChild("Backpack")
	if not back then
		return
	end
	local best, bestScore = nil, -1
	for _, tool in ipairs(back:GetChildren()) do
		if tool:IsA("Tool") then
			local score = 0
			for _, v in ipairs(tool:GetDescendants()) do
				if v:IsA("NumberValue") and (v.Name == "Damage" or v.Name == "Power") then
					score = score + v.Value
				end
			end
			if score > bestScore then
				best, bestScore = tool, score
			end
		end
	end
	if best then
		local h = humanoid()
		if h then
			pcall(function()
				h:EquipTool(best)
			end)
		end
	end
end

function Combat.Start()
	Combat.active = true
end

function Combat.Stop()
	Combat.active = false
end

function Combat.IsRunning()
	return Combat.active
end

---------------------------------------------------------------------------
-- BANNER: MODULES — QUEST DATA
---------------------------------------------------------------------------
local ISLANDS = {
	{ island = "Pirate Starter", lvl = 1, quest = "BanditQuest", slot = 1, mob = "Bandit" },
	{ island = "Jungle", lvl = 10, quest = "MonkeyQuest", slot = 1, mob = "Monkey" },
	{ island = "Jungle", lvl = 15, quest = "JungleQuest", slot = 2, mob = "Gorilla" },
	{ island = "Pirate Village", lvl = 30, quest = "PirateQuest", slot = 1, mob = "Pirate" },
	{ island = "Pirate Village", lvl = 40, quest = "PirateQuest", slot = 2, mob = "Brute" },
	{ island = "Desert", lvl = 60, quest = "DesertQuest", slot = 1, mob = "Desert Bandit" },
	{ island = "Desert", lvl = 75, quest = "DesertQuest", slot = 2, mob = "Desert Officer" },
	{ island = "Frozen Village", lvl = 90, quest = "FrozenQuest", slot = 1, mob = "Snow Bandit" },
	{ island = "Frozen Village", lvl = 100, quest = "FrozenQuest", slot = 2, mob = "Snowman" },
	{ island = "Marine Fortress", lvl = 120, quest = "MarineQuest", slot = 1, mob = "Chief Petty Officer" },
	{ island = "Lower Skylands", lvl = 150, quest = "SkyQuest", slot = 1, mob = "Sky Bandit" },
	{ island = "Lower Skylands", lvl = 175, quest = "SkyQuest", slot = 2, mob = "Dark Master" },
	{ island = "Prison", lvl = 190, quest = "PrisonQuest", slot = 1, mob = "Prisoner" },
	{ island = "Prison", lvl = 225, quest = "PrisonQuest", slot = 2, mob = "Dangerous Prisoner" },
	{ island = "Colosseum", lvl = 250, quest = "ColosseumQuest", slot = 1, mob = "Toga Warrior" },
	{ island = "Colosseum", lvl = 275, quest = "ColosseumQuest", slot = 2, mob = "Gladiator" },
	{ island = "Magma Village", lvl = 300, quest = "MagmaQuest", slot = 1, mob = "Military Soldier" },
	{ island = "Magma Village", lvl = 340, quest = "MagmaQuest", slot = 2, mob = "Military Spy" },
	{ island = "Underwater City", lvl = 375, quest = "FishmanQuest", slot = 1, mob = "Fishman Warrior" },
	{ island = "Underwater City", lvl = 415, quest = "FishmanQuest", slot = 2, mob = "Fishman Commando" },
	{ island = "Middle Skylands", lvl = 450, quest = "SkyQuest", slot = 3, mob = "God's Guard" },
	{ island = "Upper Skylands", lvl = 475, quest = "SkyQuest", slot = 4, mob = "Shanda" },
	{ island = "Upper Skylands", lvl = 525, quest = "SkyQuest", slot = 5, mob = "Royal Squad" },
	{ island = "Upper Skylands", lvl = 575, quest = "SkyQuest", slot = 6, mob = "Royal Soldier" },
	{ island = "Fountain City", lvl = 625, quest = "FountainQuest", slot = 1, mob = "Galley Pirate" },
	{ island = "Fountain City", lvl = 660, quest = "FountainQuest", slot = 2, mob = "Galley Captain" },
}

local function bestQuestFor(lv)
	local pick
	for _, e in ipairs(ISLANDS) do
		if lv >= e.lvl then
			pick = e
		end
	end
	return pick
end

---------------------------------------------------------------------------
-- BANNER: MODULES — NAVIGATOR
---------------------------------------------------------------------------
local Navigator = {}
Navigator.active = false

function Navigator.IslandCFrame(name)
	local map = Workspace:FindFirstChild("Map")
	if map then
		local node = map:FindFirstChild(name, true)
		if node and node:IsA("BasePart") then
			return node.CFrame + Vector3.new(0, 60, 0)
		end
	end
	-- fallback: known static anchors (coarse, verification list covers this)
	local anchors = {
		["Pirate Starter"] = Vector3.new(-1140, 20, 3830),
		["Jungle"] = Vector3.new(-1320, 20, 3250),
		["Pirate Village"] = Vector3.new(-1050, 20, 2900),
		["Desert"] = Vector3.new(920, 20, 4240),
		["Frozen Village"] = Vector3.new(1150, 20, 4000),
		["Marine Fortress"] = Vector3.new(-4900, 60, 4100),
		["Lower Skylands"] = Vector3.new(-3300, 300, 3200),
		["Prison"] = Vector3.new(4850, 60, 1000),
		["Colosseum"] = Vector3.new(-1450, 60, -600),
		["Magma Village"] = Vector3.new(-5200, 40, 4900),
		["Underwater City"] = Vector3.new(61000, 1600, 1600),
		["Middle Skylands"] = Vector3.new(-13000, 900, 4800),
		["Upper Skylands"] = Vector3.new(-7800, 1700, -5200),
		["Fountain City"] = Vector3.new(5300, 200, 4000),
	}
	local a = anchors[name]
	if a then
		return CFrame.new(a)
	end
	return nil
end

function Navigator.Start()
	Navigator.active = true
end

function Navigator.Stop()
	Navigator.active = false
end

function Navigator.IsRunning()
	return Navigator.active
end

function Navigator.TravelToIsland(name)
	local cf = Navigator.IslandCFrame(name)
	if not cf then
		Notify.Push("Island not found: " .. tostring(name), "warn")
		return false
	end
	if state.lastIsland ~= name then
		state.lastIsland = name
		Config.QueueSave()
		Notify.Push("Island changed: " .. name)
	end
	local wasFlying = Flight.active
	if not wasFlying then
		Flight.Start()
	end
	-- climb, cruise, spiral descend
	local _, hrp = humanoid()
	if hrp then
		local climb = hrp.Position + Vector3.new(0, 100, 0)
		Flight.GoTo(climb, 12)
	end
	Flight.GoToColumn(cf.Position + Vector3.new(0, 10, 0), 60)
	if not wasFlying then
		Flight.Stop()
	end
	return true
end

---------------------------------------------------------------------------
-- BANNER: MODULES — STORAGE / DUPLICATES
---------------------------------------------------------------------------
local Storage = {}
Storage.cap = 1

function Storage.RefreshHeld()
	local counts = {}
	local char = LP and LP.Character
	local back = LP and LP:FindFirstChild("Backpack")
	local containers = { char, back }
	for _, c in ipairs(containers) do
		if c then
			for _, tool in ipairs(c:GetChildren()) do
				if tool:IsA("Tool") then
					local rank, base = fruitRank(tool.Name)
					if rank then
						counts[base] = (counts[base] or 0) + 1
					end
				end
			end
		end
	end
	local ok, inv = pcall(function()
		return CommF("getInventory")
	end)
	if ok and type(inv) == "table" then
		for name, data in pairs(inv) do
			local rank, base = fruitRank(tostring(name))
			if rank and type(data) == "table" and data.Count then
				counts[base] = (counts[base] or 0) + (tonumber(data.Count) or 0)
			end
		end
	end
	state.held = counts
	state.lastHeldRefresh = os.clock()
end

function Storage.Cap()
	local attr = LP and LP:GetAttribute("FruitStorage")
	if type(attr) == "number" and attr > 0 then
		Storage.cap = math.floor(attr)
	else
		Storage.cap = math.max(1, math.floor(settings.storageCapOverride or 1))
	end
	return Storage.cap
end

function Storage.HeldOf(base)
	if os.clock() - state.lastHeldRefresh > 1.5 then
		Storage.RefreshHeld()
	end
	return state.held[base] or 0
end

function Storage.DropFruit(tool)
	if not tool then
		return false
	end
	local h = humanoid()
	if h and h:GetState() ~= Enum.HumanoidStateType.Dead then
		local equipped = LP.Character and LP.Character:FindFirstChildOfClass("Tool")
		if equipped == tool then
			-- re-equip something else first
			local back = LP:FindFirstChild("Backpack")
			if back then
				for _, other in ipairs(back:GetChildren()) do
					if other:IsA("Tool") and other ~= tool then
						pcall(function()
							h:EquipTool(other)
						end)
						break
					end
				end
			end
		end
	end
	local ok = pcall(function()
		tool.Parent = Workspace
	end)
	if ok then
		return true
	end
	pcall(function()
		CommF("SellFruit", tool.Name)
	end)
	return false
end

---------------------------------------------------------------------------
-- BANNER: MODULES — FRUIT HUNTER
---------------------------------------------------------------------------
local FruitHunter = {}
FruitHunter.active = false
FruitHunter.busy = false

local function scanFruits()
	local out = {}
	local root = Workspace:FindFirstChild("Fruits") or Workspace
	for _, obj in ipairs(root:GetChildren()) do
		if obj:IsA("BasePart") or obj:IsA("Model") then
			local rank, base = fruitRank(obj.Name)
			if rank then
				local hasHandle = obj:FindFirstChild("Handle")
				local prompt = obj:FindFirstChildOfClass("ProximityPrompt")
					or (obj:FindFirstChild("Handle") and obj.Handle:FindFirstChildOfClass("ProximityPrompt"))
				if hasHandle or prompt or obj:IsA("BasePart") then
					local part = obj:IsA("BasePart") and obj or obj:FindFirstChild("Handle")
					if part then
						table.insert(out, { inst = obj, part = part, rank = rank, base = base })
					end
				end
			end
		end
	end
	return out
end

local function fruitPending()
	if not settings.masterEnable or not FruitHunter.active or FruitHunter.busy then
		return false
	end
	if os.clock() - state.lastScan < settings.scanInterval then
		return false
	end
	state.lastScan = os.clock()
	state.fruitCache = scanFruits()
	for _, f in ipairs(state.fruitCache) do
		if settings.grabAll or f.rank >= settings.minRarity then
			if settings.skipKnownDuplicates then
				local held = Storage.HeldOf(f.base)
				if held >= Storage.Cap() then
					continue
				end
			end
			return true
		end
	end
	return false
end

local function grabOne(f)
	if not f.inst.Parent then
		return false
	end
	local _, hrp = humanoid()
	if not hrp then
		return false
	end
	Notify.Push("Fruit detected: " .. f.base .. " (" .. RARITY_NAME[f.rank] .. ")")
	acquireMove()
	local wasFlying = Flight.active
	if not wasFlying then
		Flight.Start()
	end
	local hover = f.part.Position + Vector3.new(0, 3, 0)
	if math.abs(f.part.Position.Y - hrp.Position.Y) > 40 then
		Flight.GoToColumn(hover, 40)
	else
		Flight.GoTo(hover, 25)
	end

	-- 8s pickup confirmation window
	local t = 0
	local confirmed = false
	while t < 8 do
		if not f.inst.Parent then
			confirmed = true
			break
		end
		local back = LP and LP:FindFirstChild("Backpack")
		if back then
			for _, tool in ipairs(back:GetChildren()) do
				if tool:IsA("Tool") and fruitRank(tool.Name) then
					confirmed = true
					break
				end
			end
		end
		if confirmed then
			break
		end
		local prompt = f.inst:FindFirstChildOfClass("ProximityPrompt")
		if prompt then
			pcall(function()
				fireproximityprompt(prompt)
			end)
		end
		task.wait(0.25)
		t = t + 0.25
	end

	if not wasFlying then
		Flight.Stop()
	end
	releaseMove()

	if confirmed then
		Notify.Push("Fruit secured: " .. f.base)
		Storage.RefreshHeld()
		if not settings.grabAll and settings.skipKnownDuplicates == false then
			-- grabbed deliberately; nothing else to do
		end
		if settings.skipKnownDuplicates == false then
			local held = Storage.HeldOf(f.base)
			if held > Storage.Cap() then
				local char = LP and LP.Character
				local tool
				if char then
					for _, c in ipairs(char:GetChildren()) do
						if c:IsA("Tool") and fruitRank(c.Name) == f.rank then
							tool = c
						end
					end
				end
				if tool then
					Storage.DropFruit(tool)
					Notify.Push("Duplicate dropped: " .. f.base)
				end
			end
		end
	else
		Notify.Push("Pickup unconfirmed: " .. f.base, "warn")
	end
	return confirmed
end

function FruitHunter.Start()
	FruitHunter.active = true
end

function FruitHunter.Stop()
	FruitHunter.active = false
end

function FruitHunter.IsRunning()
	return FruitHunter.active
end

local function fruitRun()
	FruitHunter.busy = true
	local list = state.fruitCache
	for _, f in ipairs(list) do
		if not state.running then
			break
		end
		if f.inst.Parent then
			local rank, base = fruitRank(f.inst.Name)
			if rank then
				local gate = settings.grabAll or rank >= settings.minRarity
				local held = Storage.HeldOf(base)
				local cap = Storage.Cap()
				if gate and (not settings.skipKnownDuplicates or held < cap) then
					grabOne({ inst = f.inst, part = f.part, rank = rank, base = base })
				elseif gate and held >= cap then
					Notify.Push("Already have " .. base)
				end
			end
		end
		task.wait(0.15)
	end
	FruitHunter.busy = false
end

---------------------------------------------------------------------------
-- BANNER: MODULES — GACHA
---------------------------------------------------------------------------
local Gacha = {}
Gacha.active = false
Gacha.busy = false
Gacha.COOLDOWN = 2 * 3600
Gacha.cost = 100000

local function resolveGacha()
	local cached = state.gachaInstance
	if cached and cached.Parent then
		return cached
	end
	state.gachaInstance = nil
	local names = { "Gacha", "Fruit Gacha", "GachaMachine", "Gacha Machine" }
	local found
	for _, n in ipairs(Workspace:GetDescendants()) do
		for _, target in ipairs(names) do
			if n.Name == target then
				found = n
				break
			end
		end
		if found then
			break
		end
	end
	if not found then
		for _, p in ipairs(Workspace:GetDescendants()) do
			if p:IsA("ProximityPrompt") and string.find(p.Parent.Name, "Gacha", 1, true) then
				found = p
				break
			end
		end
	end
	state.gachaInstance = found
	return found
end

local function readGachaCooldown()
	local inst = state.gachaInstance
	if not inst then
		return nil
	end
	local texts = {}
	if inst:IsA("ProximityPrompt") then
		table.insert(texts, inst.ObjectText)
		table.insert(texts, inst.ActionText)
	else
		for _, d in ipairs(inst:GetDescendants()) do
			if d:IsA("TextLabel") or d:IsA("TextBox") then
				table.insert(texts, d.Text)
			end
		end
	end
	for _, t in ipairs(texts) do
		local a, b, c = string.match(tostring(t), "(%d+)%s*[:hms]%s*(%d*)")
		if a then
			local total = tonumber(a) or 0
			if string.find(tostring(t), "h", 1, true) then
				total = total * 3600
			elseif string.find(tostring(t), "m", 1, true) then
				total = total * 60
			end
			if b and tonumber(b) then
				total = total + tonumber(b) * 60
			end
			return total
		end
	end
	return nil
end

local function gachaReady()
	local cd = readGachaCooldown()
	if cd then
		return cd <= 0
	end
	return (os.time() - state.gachaLastRoll) >= Gacha.COOLDOWN
end

local function gachaPending()
	if not settings.masterEnable or not Gacha.active or Gacha.busy then
		return false
	end
	if not gachaReady() then
		return false
	end
	if beli() < Gacha.cost + settings.beliFloor then
		return false
	end
	if settings.rollOnlyIfStorageFree then
		Storage.RefreshHeld()
		local cap = Storage.Cap()
		for base in pairs(FRUITS) do
			if (state.held[base] or 0) < cap then
				return true
			end
		end
		return false
	end
	return true
end

local function doRoll()
	Gacha.busy = true
	local inst = resolveGacha()
	if not inst then
		Notify.Push("Gacha machine not found", "warn")
		Gacha.busy = false
		return
	end

	local back = LP and LP:FindFirstChild("Backpack")
	local before = back and #back:GetChildren() or 0

	for attempt = 1, 3 do
		if inst:IsA("ProximityPrompt") then
			pcall(function()
				fireproximityprompt(inst)
			end)
		else
			pcall(function()
				CommE("Gacha", inst.Name)
			end)
		end
		task.wait(0.8)
		local after = back and #back:GetChildren() or 0
		if after > before then
			break
		end
	end

	state.gachaLastRoll = os.time()
	settings.lastGachaRoll = state.gachaLastRoll
	Config.WriteNow()
	Notify.Push("Gacha rolled")
	Gacha.busy = false
end

function Gacha.Start()
	Gacha.active = true
end

function Gacha.Stop()
	Gacha.active = false
end

function Gacha.IsRunning()
	return Gacha.active
end

local function gachaRun()
	doRoll()
end

---------------------------------------------------------------------------
-- BANNER: MODULES — LEVELER
---------------------------------------------------------------------------
local Leveler = {}
Leveler.active = false
Leveler.stateName = "IDLE"
Leveler.progress = 0
Leveler.target = nil
Leveler.suspended = false
Leveler.fails = 0

local QSTATE = {
	IDLE = "IDLE",
	TRAVEL_TO_ISLAND = "TRAVEL_TO_ISLAND",
	FIND_QUEST_GIVER = "FIND_QUEST_GIVER",
	ACCEPT_QUEST = "ACCEPT_QUEST",
	GRIND = "GRIND",
	RETURN_AND_COMPLETE = "RETURN_AND_COMPLETE",
	CHECK_LEVEL_GATE = "CHECK_LEVEL_GATE",
	NEXT_ISLAND = "NEXT_ISLAND",
}

local function questCounter()
	local gui = LP and LP:FindFirstChild("PlayerGui")
	if not gui then
		return 0
	end
	for _, d in ipairs(gui:GetDescendants()) do
		if d:IsA("TextLabel") and string.find(d.Text, "%d+/%d+") then
			local a = string.match(d.Text, "(%d+)/(%d+)")
			if a then
				return tonumber(a) or 0
			end
		end
	end
	return 0
end

local function findNPC(questName)
	local map = Workspace:FindFirstChild("Map")
	if not map then
		return nil
	end
	for _, d in ipairs(map:GetDescendants()) do
		if d:IsA("Model") and (d.Name == questName or (d:GetAttribute("QuestName") == questName)) then
			return d
		end
	end
	return nil
end

function Leveler.Start()
	Leveler.active = true
	Leveler.stateName = QSTATE.IDLE
end

function Leveler.Stop()
	Leveler.active = false
	Leveler.stateName = QSTATE.IDLE
end

function Leveler.IsRunning()
	return Leveler.active
end

function Leveler.Suspend()
	if Leveler.active then
		Leveler.suspended = true
		Leveler.saved = { stateName = Leveler.stateName, target = Leveler.target }
	end
end

function Leveler.Resume()
	if Leveler.suspended then
		Leveler.suspended = false
		if Leveler.saved then
			Leveler.stateName = Leveler.saved.stateName
			Leveler.target = Leveler.saved.target
		end
	end
end

function Leveler.IsSuspended()
	return Leveler.suspended
end

local function setState(s)
	Leveler.stateName = s
end

local function grindStep(entry)
	local radius = settings.combatRadius
	local enemies = Combat.Enemies(radius, entry.mob)
	if #enemies == 0 then
		return false
	end
	local target = enemies[1]
	local _, hrp = humanoid()
	if not hrp then
		return false
	end
	local hover
	if settings.flyWhileGrinding then
		hover = target.root.Position + Vector3.new(math.random(-4, 4), math.random(8, 12), math.random(-4, 4))
		if not Flight.active then
			Flight.Start()
		end
		Flight.GoTo(hover, 10)
	else
		if Flight.active then
			Flight.Stop()
		end
		pcall(function()
			hrp.CFrame = CFrame.new(target.root.Position + Vector3.new(0, 3, 0))
		end)
	end
	if settings.fastAttack then
		Combat.Swing()
	else
		local tool = LP.Character and LP.Character:FindFirstChildOfClass("Tool")
		if tool then
			pcall(function()
				tool:Activate()
			end)
		end
	end
	task.wait(settings.killDelay)
	return true
end

local function levelerTick()
	if not Leveler.active or Leveler.suspended then
		return
	end
	if not settings.masterEnable then
		return
	end

	local lv = level()
	if lv >= 700 and not Leveler.secondSeaDone then
		setState(QSTATE.CHECK_LEVEL_GATE)
	end

	local entry = bestQuestFor(lv)
	if not entry then
		return
	end

	if Leveler.stateName == QSTATE.IDLE or Leveler.stateName == QSTATE.NEXT_ISLAND then
		setState(QSTATE.TRAVEL_TO_ISLAND)
		Leveler.target = entry
	elseif Leveler.stateName == QSTATE.TRAVEL_TO_ISLAND then
		local npc = findNPC(entry.quest)
		if npc and npc:FindFirstChild("HumanoidRootPart") then
			local dest = npc.HumanoidRootPart.Position + Vector3.new(0, 4, 0)
			local _, hrp = humanoid()
			if hrp and (hrp.Position - dest).Magnitude < 25 then
				setState(QSTATE.ACCEPT_QUEST)
			else
				Navigator.TravelToIsland(entry.island)
			end
		else
			Navigator.TravelToIsland(entry.island)
			setState(QSTATE.ACCEPT_QUEST)
		end
	elseif Leveler.stateName == QSTATE.ACCEPT_QUEST then
		CommF("StartQuest", entry.quest, entry.slot)
		Notify.Push("Quest accepted: " .. entry.quest)
		setState(QSTATE.GRIND)
	elseif Leveler.stateName == QSTATE.GRIND then
		if not grindStep(entry) then
			Leveler.fails = Leveler.fails + 1
			if Leveler.fails >= 3 then
				Leveler.fails = 0
				setState(QSTATE.TRAVEL_TO_ISLAND)
			end
		else
			Leveler.fails = 0
		end
		local prog = questCounter()
		Leveler.progress = prog
		if prog > 0 and prog >= 1 then
			setState(QSTATE.RETURN_AND_COMPLETE)
		end
	elseif Leveler.stateName == QSTATE.RETURN_AND_COMPLETE then
		local npc = findNPC(entry.quest)
		if npc and npc:FindFirstChild("HumanoidRootPart") then
			local _, hrp = humanoid()
			local dest = npc.HumanoidRootPart.Position + Vector3.new(0, 4, 0)
			if hrp and (hrp.Position - dest).Magnitude > 25 then
				Flight.Start()
				Flight.GoTo(dest, 25)
			end
		end
		CommF("CompleteQuest")
		setState(QSTATE.CHECK_LEVEL_GATE)
	elseif Leveler.stateName == QSTATE.CHECK_LEVEL_GATE then
		local lvNow = level()
		if lvNow >= 700 and not Leveler.secondSeaDone then
			Notify.Push("Second Sea unlocked")
			CommF("StartQuest", "MilitaryDetective", 1)
			task.wait(0.6)
			CommF("CompleteQuest")
			Leveler.secondSeaDone = true
		end
		setState(QSTATE.NEXT_ISLAND)
	else
		setState(QSTATE.IDLE)
	end
end

---------------------------------------------------------------------------
-- BANNER: PRIORITY ENGINE
---------------------------------------------------------------------------
local Priority = {}
Priority.queue = {}
Priority.lastEval = 0

function Priority.Register(name, prio, pending, run, enabledFn)
	table.insert(Priority.queue, { name = name, prio = prio, pending = pending, run = run, enabled = enabledFn })
	table.sort(Priority.queue, function(a, b)
		return a.prio > b.prio
	end)
end

function Priority.Tick()
	local now = os.clock()
	if now - Priority.lastEval < 0.25 then
		return
	end
	Priority.lastEval = now

	local best
	for _, e in ipairs(Priority.queue) do
		local ok, en = pcall(e.enabled)
		if ok and en then
			local ok2, pend = pcall(e.pending)
			if ok2 and pend then
				if not best or e.prio > best.prio then
					best = e
				end
			end
		end
	end

	if not best then
		return
	end
	if state.activeTask == best.name then
		return
	end

	if best.name ~= "QUEST" then
		if Leveler.active and not Leveler.IsSuspended() then
			Leveler.Suspend()
		end
		state.activeTask = best.name
		task.spawn(function()
			local ok, err = pcall(best.run)
			if not ok then
				Safety.Log("priority task " .. best.name .. ": " .. tostring(err))
			end
			if state.activeTask == best.name then
				state.activeTask = nil
				if Leveler.IsSuspended() then
					Leveler.Resume()
				end
			end
		end)
	else
		state.activeTask = "QUEST"
		if Leveler.IsSuspended() then
			Leveler.Resume()
		end
	end
end

---------------------------------------------------------------------------
-- BANNER: UI POPULATE
---------------------------------------------------------------------------
function UI.Populate()
	-- MAIN
	local mainScroll = UI.canvas["Main"].scroll
	divider(mainScroll, "CORE")
	toggleControl(select(2, row(mainScroll, "Master Enable", "Starts every enabled module", "TOGGLE")),
		"masterEnable", function(v)
			if v then
				Notify.Push("Max v2 enabled")
				Leveler.Start()
				FruitHunter.Start()
				Gacha.Start()
			else
				Notify.Push("Max v2 disabled")
				Leveler.Stop()
				FruitHunter.Stop()
				Gacha.Stop()
				if Flight.active then
					Flight.Stop()
				end
			end
		end)
	toggleControl(select(2, row(mainScroll, "Run On Execute", "Resume automation after load", "TOGGLE")), "runOnExecute")
	toggleControl(select(2, row(mainScroll, "Anti AFK", "Keeps the session alive", "TOGGLE")), "antiAfk")
	toggleControl(select(2, row(mainScroll, "Auto Rejoin", "Recovers from hard kicks", "TOGGLE")), "autoRejoin")
	toggleControl(select(2, row(mainScroll, "Safe Mode", "Halves all rates", "TOGGLE")), "safeMode")
	divider(mainScroll, "STATUS")
	label(mainScroll, "Level: " .. tostring(level()), 12, C.sub, false,
		UDim2.fromOffset(6, 0), UDim2.new(1, -12, 0, 18))

	-- LEVEL 700
	local lvlScroll = UI.canvas["Level 700"].scroll
	divider(lvlScroll, "LEVELER")
	toggleControl(select(2, row(lvlScroll, "Auto Quest", "Accept, grind, complete", "TOGGLE")), "autoQuest")
	toggleControl(select(2, row(lvlScroll, "Fly While Grinding", "Hover above mobs", "TOGGLE")), "flyWhileGrinding")
	toggleControl(select(2, row(lvlScroll, "Fast Attack", "Zeroed attack timers", "TOGGLE")), "fastAttack")
	toggleControl(select(2, row(lvlScroll, "Auto Equip Best Weapon", "Highest damage tool", "TOGGLE")), "autoEquipWeapon")
	toggleControl(select(2, row(lvlScroll, "Auto Haki", "Busoshoku / Kenbunshoku", "TOGGLE")), "autoHaki")
	toggleControl(select(2, row(lvlScroll, "Auto Sell", "Sells junk drops", "TOGGLE")), "autoSell")
	toggleControl(select(2, row(lvlScroll, "Skip Bosses", "Avoids boss spawns", "TOGGLE")), "skipBosses")
	lvlScroll.CanvasSize = UDim2.new(0, 0, 0, 0)

	-- FRUIT HUNTER
	local fScroll = UI.canvas["Fruit Hunter"].scroll
	divider(fScroll, "HUNTER")
	toggleControl(select(2, row(fScroll, "Grab All Fruits", "Ignore rarity gate", "TOGGLE")), "grabAll")
	toggleControl(select(2, row(fScroll, "Skip Known Duplicates", "Don't travel to held fruit", "TOGGLE")),
		"skipKnownDuplicates")
	dropdownControl(select(2, row(fScroll, "Minimum Rarity", "Used when Grab All is off", "TAP")),
		"minRarity", { 1, 2, 3, 4, 5 }, function(v)
			return RARITY_NAME[v] or "?"
		end)
	sliderControl(fScroll, "Scan Interval", 0.5, 3, "s")

	-- GACHA
	local gScroll = UI.canvas["Gacha"].scroll
	divider(gScroll, "GACHA")
	toggleControl(select(2, row(gScroll, "Auto Gacha", "Rolls on 2h cooldown", "TOGGLE")), "autoGacha")
	toggleControl(select(2, row(gScroll, "Roll Only If Storage Free", "Waits for an empty type", "TOGGLE")),
		"rollOnlyIfStorageFree")
	sliderControl(gScroll, "Beli Floor", 0, 2000000, " beli")
	buttonRow(gScroll, "Roll Now", "Force one attempt", "TAP", function()
		task.spawn(gachaRun)
	end)

	-- FLIGHT
	local flScroll = UI.canvas["Flight"].scroll
	divider(flScroll, "FLIGHT")
	buttonRow(flScroll, "Toggle Flight", "Hover state on/off", "TAP", function()
		if Flight.active then
			Flight.Stop()
		else
			Flight.Start()
		end
	end)
	sliderControl(flScroll, "Fly Speed", 200, 350, " studs/s")
	divider(flScroll, "MOBILE")
	label(flScroll, "Drag the thumbstick zone to steer. UP / DOWN buttons adjust altitude.",
		11, C.sub, false, UDim2.fromOffset(6, 0), UDim2.new(1, -12, 0, 32))
	label(flScroll, "Thumbstick and altitude buttons appear while flying.",
		11, C.sub, false, UDim2.fromOffset(6, 0), UDim2.new(1, -12, 0, 20))

	-- ATTACK
	local aScroll = UI.canvas["Attack"].scroll
	divider(aScroll, "COMBAT")
	buttonRow(aScroll, "Swing Once", "Single tool activate", "TAP", function()
		Combat.Swing()
	end)
	buttonRow(aScroll, "Equip Best", "Highest damage tool", "TAP", function()
		Combat.EquipBest()
	end)
	sliderControl(aScroll, "Combat Radius", 10, 60, " studs")
	sliderControl(aScroll, "Kill Delay", 0.05, 0.5, "s")

	-- SETTINGS
	local sScroll = UI.canvas["Settings"].scroll
	divider(sScroll, "INPUT")
	dropdownControl(select(2, row(sScroll, "Toggle Key", "Opens / closes the hub", "TAP")),
		"toggleKey", { "RightShift", "RightControl", "Z", "X", "C", "Q" }, function(v)
			return tostring(v)
		end)
	divider(sScroll, "TUNING")
	sliderControl(sScroll, "Fly Speed", 200, 350, " studs/s")
	sliderControl(sScroll, "Combat Radius", 10, 60, " studs")
	sliderControl(sScroll, "Kill Delay", 0.05, 0.5, "s")
	sliderControl(sScroll, "Scan Interval", 0.5, 3, "s")
	sliderControl(sScroll, "Beli Floor", 0, 2000000, " beli")
	fieldRow(sScroll, "Storage Cap Override", "Slots per fruit type", "storageCapOverride", function(v)
		state.storageCap = math.max(1, math.floor(v))
	end)
	divider(sScroll, "BEHAVIOUR")
	toggleControl(select(2, row(sScroll, "Skip Known Duplicates", "Skip held fruit", "TOGGLE")),
		"skipKnownDuplicates")
	toggleControl(select(2, row(sScroll, "Auto Rejoin", "Recover from kicks", "TOGGLE")), "autoRejoin")
	toggleControl(select(2, row(sScroll, "Anti AFK", "Keep session alive", "TOGGLE")), "antiAfk")
	toggleControl(select(2, row(sScroll, "Safe Mode", "Halve all rates", "TOGGLE")), "safeMode")
	toggleControl(select(2, row(sScroll, "Run On Execute", "Resume after load", "TOGGLE")), "runOnExecute")
	divider(sScroll, "CONFIG")
	buttonRow(sScroll, "Reset Config", "Delete file, restore defaults", "TAP", function()
		Config.Reset()
	end)
	buttonRow(sScroll, "Copy Config", "Copy JSON to clipboard", "TAP", function()
		Config.WriteNow()
		local payload = Config.memory.payload
		if not payload and Config.ready and CAN_ISFILE then
			local ok, body = pcall(readfile, Config.path)
			if ok then
				payload = body
			end
		end
		if payload and copyText(payload) then
			Notify.Push("Config copied")
		else
			Notify.Push("Copy unavailable on this executor", "warn")
		end
	end)
	divider(sScroll, "BUILD")
	label(sScroll, TITLE .. " " .. VERSION .. "  " .. BUILD, 11, C.accent2, true,
		UDim2.fromOffset(6, 0), UDim2.new(1, -12, 0, 16))
	label(sScroll, "File: " .. tostring(Config.path or "in-memory"), 10, C.sub, false,
		UDim2.fromOffset(6, 0), UDim2.new(1, -12, 0, 16))
end

---------------------------------------------------------------------------
-- BANNER: MOBILE FLIGHT CONTROLS
---------------------------------------------------------------------------
local touchUi = {}

local function buildTouchControls()
	if not IS_TOUCH or not UI.gui then
		return
	end
	local holder = new("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromOffset(160, 160),
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.new(0, 24, 1, -120),
		Visible = false,
		Parent = UI.gui,
	}, nil)

	local stick = new("Frame", {
		BackgroundColor3 = C.bg,
		BackgroundTransparency = 0.35,
		Size = UDim2.fromOffset(120, 120),
		Position = UDim2.fromOffset(0, 40),
		Parent = holder,
	}, nil)
	corner(stick, 60)
	stroke(stick, C.accent, 1)

	local knob = new("Frame", {
		BackgroundColor3 = C.accent2,
		Size = UDim2.fromOffset(44, 44),
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Parent = stick,
	}, nil)
	corner(knob, 22)

	local dir = Vector2.zero
	local active = false
	stick.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch then
			active = true
		end
	end)
	stick.InputChanged:Connect(function(input)
		if active and input.UserInputType == Enum.UserInputType.Touch then
			local rel = input.Position - stick.AbsolutePosition - stick.AbsoluteSize / 2
			dir = Vector2.new(rel.X / 60, rel.Y / 60)
			if dir.Magnitude > 1 then
				dir = dir.Unit
			end
			knob.Position = UDim2.fromScale(0.5 + dir.X * 0.42, 0.5 + dir.Y * 0.42)
		end
	end)
	stick.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.Touch then
			active = false
			dir = Vector2.zero
			TweenService:Create(knob, TweenInfo.new(0.15), {
				Position = UDim2.fromScale(0.5, 0.5),
			}):Play()
		end
	end)

	local upBtn = new("TextButton", {
		BackgroundColor3 = C.accent,
		Font = FONT_B,
		TextSize = 16,
		TextColor3 = Color3.fromRGB(255, 255, 255),
		Text = "^",
		Size = UDim2.fromOffset(48, 48),
		Position = UDim2.fromOffset(130, 40),
		Parent = holder,
	}, nil)
	corner(upBtn, 24)
	local downBtn = new("TextButton", {
		BackgroundColor3 = C.accent,
		Font = FONT_B,
		TextSize = 16,
		TextColor3 = Color3.fromRGB(255, 255, 255),
		Text = "v",
		Size = UDim2.fromOffset(48, 48),
		Position = UDim2.fromOffset(130, 94),
		Parent = holder,
	}, nil)
	corner(downBtn, 24)

	touchUi.holder = holder
	touchUi.dir = function()
		return dir
	end
	touchUi.vertical = 0
	upBtn.MouseButton1Down:Connect(function()
		touchUi.vertical = 1
	end)
	upBtn.MouseButton1Up:Connect(function()
		touchUi.vertical = 0
	end)
	downBtn.MouseButton1Down:Connect(function()
		touchUi.vertical = -1
	end)
	downBtn.MouseButton1Up:Connect(function()
		touchUi.vertical = 0
	end)
end

---------------------------------------------------------------------------
-- BANNER: MAIN LOOP
---------------------------------------------------------------------------
local function startLoop()
	local fpsAccum, fpsFrames = 0, 0

	addConn(RunService.RenderStepped:Connect(function(dt)
		-- fps
		fpsAccum = fpsAccum + dt
		fpsFrames = fpsFrames + 1
		if fpsAccum >= 0.5 then
			state.fps = math.floor(fpsFrames / fpsAccum)
			fpsAccum, fpsFrames = 0, 0
		end

		-- manual flight steering
		if Flight.active and touchUi.dir and touchUi.holder then
			local cam = Workspace.CurrentCamera
			if cam then
				local d = touchUi.dir()
				local _, hrp = humanoid()
				if hrp and fPart then
					local move = (cam.CFrame.LookVector * -d.Y + cam.CFrame.RightVector * d.X)
					move = Vector3.new(move.X, 0, move.Z)
					local target = fPart.Position + move * 60
						+ Vector3.new(0, touchUi.vertical * 40, 0)
					Flight.Step(target, settings.flySpeed, dt)
				end
			end
		end
	end))

	addConn(RunService.Heartbeat:Connect(function()
		if settings.masterEnable and settings.fastAttack then
			local char = LP and LP.Character
			if char then
				local cf = char:FindFirstChild("CombatFramework")
				if cf then
					local ac = cf:FindFirstChild("activeController")
					if ac then
						for _, v in ipairs(ac:GetChildren()) do
							if v:IsA("NumberValue") then
								pcall(function()
									v.Value = 0
								end)
							end
						end
					end
				end
			end
		end
	end))

	-- ping / watermark
	task.spawn(function()
		while state.running do
			if Stats then
				local ok, item = pcall(function()
					return Stats.Network.ServerStatsItem["Data Ping"]
				end)
				if ok and item then
					local ok2, v = pcall(function()
						return item:GetValue()
					end)
					if ok2 then
						state.ping = math.floor(v)
					end
				end
			end
			if UI.watermark then
				UI.watermark.fps.Text = "FPS " .. tostring(state.fps)
				UI.watermark.ping.Text = "PING " .. tostring(state.ping)
			end
			task.wait(0.5)
		end
	end)

	-- engine tick
	task.spawn(function()
		while state.running do
			Priority.Tick()
			if state.activeTask == "QUEST" or state.activeTask == nil then
				local ok, err = pcall(levelerTick)
				if not ok then
					Safety.Log(err)
				end
			end
			task.wait(0.1)
		end
	end)

	-- storage refresh
	task.spawn(function()
		while state.running do
			pcall(Storage.RefreshHeld)
			pcall(Storage.Cap)
			task.wait(1.5)
		end
	end)
end

---------------------------------------------------------------------------
-- BANNER: INPUT BINDINGS
---------------------------------------------------------------------------
local function bindInput()
	addConn(UIS.InputBegan:Connect(function(input, gp)
		if gp then
			return
		end
		if input.KeyCode == Enum.KeyCode[settings.toggleKey or "RightShift"] then
			UI.Toggle()
		end
	end))

	-- anti afk
	addConn(LP.Idled:Connect(function()
		if not settings.antiAfk or not VirtualUser then
			return
		end
		pcall(function()
			VirtualUser:CaptureController()
			VirtualUser:ClickButton2(Vector2.new())
		end)
	end))

	-- respawn handling
	addConn(LP.CharacterAdded:Connect(function()
		task.wait(2)
		if Flight.active then
			Flight.Stop()
			task.wait(0.4)
			Flight.Start()
		end
		if settings.autoEquipWeapon then
			Combat.EquipBest()
		end
		Notify.Push("Respawned, resuming")
	end))
end

---------------------------------------------------------------------------
-- BANNER: PRIORITY REGISTRATION
---------------------------------------------------------------------------
local function registerPriorities()
	Priority.Register("FRUIT_SPAWN", 100, fruitPending, fruitRun, function()
		return settings.masterEnable and settings.grabAll ~= nil
	end)
	Priority.Register("GACHA_ROLL", 80, gachaPending, gachaRun, function()
		return settings.masterEnable and settings.autoGacha
	end)
	Priority.Register("QUEST", 50, function()
		return settings.masterEnable and settings.autoQuest
	end, levelerTick, function()
		return settings.masterEnable and settings.autoQuest
	end)
end

---------------------------------------------------------------------------
-- BANNER: UNLOAD
---------------------------------------------------------------------------
local function Unload()
	state.running = false
	Config.WriteNow()
	clearConns()
	pcall(function()
		Leveler.Stop()
	end)
	pcall(function()
		FruitHunter.Stop()
	end)
	pcall(function()
		Gacha.Stop()
	end)
	pcall(function()
		Combat.Stop()
	end)
	pcall(function()
		if Flight.active then
			Flight.Stop()
		end
	end)
	pcall(function()
		local h = humanoid()
		if h then
			h.WalkSpeed = 16
			h.PlatformStand = false
		end
		local _, hrp = humanoid()
		if hrp then
			hrp.AssemblyLinearVelocity = Vector3.zero
		end
	end)
	releaseMove()
	pcall(UI.Destroy)
	table.clear(state.fruitCache)
	table.clear(state.held)
	if getgenv then
		getgenv().Maxv2 = nil
	end
end

---------------------------------------------------------------------------
-- BANNER: INIT
---------------------------------------------------------------------------
local function Init()
	if getgenv and getgenv().Maxv2 and type(getgenv().Maxv2.Unload) == "function" then
		pcall(getgenv().Maxv2.Unload)
	end

	Config.Setup()
	local loaded = Config.Load()

	if not Config.ready and Notify then
		Notify.Push("Settings will not survive rejoin on this executor", "warn")
	end

	local built = UI.Build()
	if not built then
		warn("[Maxv2] no valid UI parent")
		return
	end

	if IS_TOUCH then
		buildTouchControls()
	end

	registerPriorities()
	bindInput()
	startLoop()

	if settings.masterEnable then
		Leveler.Start()
		FruitHunter.Start()
		Gacha.Start()
	end

	-- restore orb visibility for saved state
	if not state.open and UI.orb then
		UI.orb.Visible = true
	end

	if loaded and settings.runOnExecute then
		later(3, function()
			Notify.Push("Resumed from saved config")
			settings.masterEnable = true
			if UI.controls.masterEnable then
				UI.controls.masterEnable.Set(true)
			end
		end)
	end

	if getgenv then
		getgenv().Maxv2 = { Unload = Unload, Version = VERSION }
	end

	Notify.Push(TITLE .. " " .. VERSION .. " loaded")
end

guarded(Init, "init")()

-- Usage:
--   Execute via loader.lua. Toggle with the bound key or the floating orb.
--   Master Enable arms every module. Config saves to disk 0.4s after any change.
--   Re-executing restores the previous configuration exactly.
