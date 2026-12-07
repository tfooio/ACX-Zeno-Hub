-- Anime Champions X hub. Obsidian UI (same as the old Chest Hunter), blue accent, config autosaved per account.
-- Feature loops are added in the FEATURES section once the real remotes are confirmed after release.
local Players = game:GetService("Players")
local VirtualUser = game:GetService("VirtualUser")
local LP = Players.LocalPlayer
local env = getgenv()
-- Speed rule (owner, 2026-11-30): no waits unless something needs one. Loops that used to sleep a fixed 5-25 s at start now wait for the game's own loading screen
-- (JoinLoadingScreen) to be gone instead. Do not touch the world before that: it stuck the game at 32% "Syncing the world".
-- The whole hub waits for it (see below): on 2026-11-30 the game hung at 32% with "Replecs_RequestFull ... buffer expected, got Instance" in the game's own boot
-- when the hub started while the loading screen was still up and required the game's client modules before the game did.
local startedAt, sawLoading = os.clock(), false
local function gameReady()
	local pg = LP:FindFirstChild("PlayerGui")
	if not (game:IsLoaded() and LP.Character ~= nil and pg ~= nil) then return false end
	if pg:FindFirstChild("JoinLoadingScreen") then sawLoading = true return false end
	return sawLoading or os.clock() - startedAt > 3 -- places entered by a teleport show no loading screen; on a fresh join it already exists when this runs
end
local function waitReady() while not gameReady() do task.wait(0.25) end end
-- Settings whose drop-down list is only filled some seconds after the config is loaded (raid tier labels depend on the opened tier, champion and fruit lists on what is
-- owned). A saved choice is not in the list yet when SaveManager:Load runs, so it was dropped and the next autosave overwrote it with the default (the raid tier fell back
-- to "1 (open)", Auto Feed's picks were lost). The saved values are kept here and applied when the list is built; autosaving waits until they are (see the end of the file).
local pendingRestore = {}

if game.GameId ~= 10778033190 then -- Anime Champions X only (the lobby, hub and every instance share this GameId)
	warn("[Zeno Hub] This script only runs in Anime Champions X.")
	return
end
waitReady() -- before anything below touches the game (UI build, config modules, bind())

if env.ACXUnload then pcall(env.ACXUnload) end -- re-running replaces the old copy

local REPO = "https://raw.githubusercontent.com/deividcomsono/Obsidian/67c9cde7647456d60eec215257e938fbbe8688be/"
local ROOT = "AnimeChampionsX"
local QX = { WI = { alien = "rbxassetid://127430896495255", pirate = "rbxassetid://118279788961151", ninja = "rbxassetid://106161431904990", city = "rbxassetid://71339235692533", ant = "rbxassetid://120569505279807" }, WL = { alien = "Blue Planet", pirate = "Pirate Town", ninja = "Land of Ninjas", city = "Curse City", ant = "Ant Invasion" }, flagSince = {}, bossFile = ROOT .. "/quest_boss_" .. LP.UserId .. ".txt", stats = {}, cards = {} } -- helpers in one table: the main chunk is at Luau's 200-local limit
-- card counters survive place changes (the hub reloads in every new place) and reset each day, per account
QX.statsFile = ROOT .. "/stats_" .. LP.UserId .. ".json"
do
	local day = os.date("%Y-%m-%d")
	local ok, t = pcall(function() return game:GetService("HttpService"):JSONDecode(readfile(QX.statsFile)) end)
	if ok and type(t) == "table" and t.day == day then QX.stats = t end
	QX.stats.day = day
end
local CACHE = ROOT .. "/Cache"
-- Read the saved config's raw JSON now, before any feature below builds its dropdowns, and fill pendingRestore from it. Doing this later (found 2026-11-30: it sat in
-- the Settings section, near the end of the file) was too late for RaidTier: that dropdown's one-time setup runs earlier in the script and had already finished its
-- only check of pendingRestore.RaidTier (which was still empty) by the time this ran, so the saved tier was never applied and the 2-minute autosave fallback had to
-- catch it every single reload.
do
	local autoPath = ROOT .. "/settings/" .. LP.UserId .. "/autosave.json"
	-- A save cut off by a closed game (the executor's client is closed and relaunched often) leaves a half-written file; the hub then started from the defaults and the 5 s
	-- autosave wrote them over what was left (found 2026-12-06: "Failed to decode config data", webhook and every setting gone). Every good save is copied to autosave.json.bak
	-- (see the Settings section); a file that does not decode is replaced by that copy before anything reads it, and kept as .corrupt.
	local function decodes(p) local ok, d = pcall(function() return game:GetService("HttpService"):JSONDecode(readfile(p)) end) return ok and type(d) == "table" and type(d.objects) == "table" end
	if isfile(autoPath) and not decodes(autoPath) then
		pcall(writefile, autoPath .. ".corrupt", readfile(autoPath))
		if isfile(autoPath .. ".bak") and decodes(autoPath .. ".bak") then
			pcall(writefile, autoPath, readfile(autoPath .. ".bak"))
			QX.configNote = "ERROR config file was unreadable, restored the last good copy (.bak); the bad one is kept as autosave.json.corrupt"
		else
			QX.configNote = "ERROR config file was unreadable and there is no good copy; starting from the defaults (bad file kept as autosave.json.corrupt)"
		end
	end
	if isfile(autoPath) then
		local okj, data = pcall(function() return game:GetService("HttpService"):JSONDecode(readfile(autoPath)) end)
		if okj and type(data) == "table" then
			for _, o in data.objects or {} do
				if (o.idx == "RaidTier" or o.idx == "FeedUnits" or o.idx == "FeedFruit") and o.value ~= nil then
					if type(o.value) ~= "table" or next(o.value) ~= nil then pendingRestore[o.idx] = o.value end
				end
			end
		end
	end
end
if not isfolder(ROOT) then makefolder(ROOT) end
if not isfolder(CACHE) then makefolder(CACHE) end

-- Log file AnimeChampionsX/Logs/<name>_<date>.log: one line per fact, grep ERROR to find failures. The same line within 60 s is written once,
-- so a loop that fails every second does not flood the file. (Added 2026-11-30: the executor console is not captured by the dev tools.)
local LOGDIR = ROOT .. "/Logs"
if not isfolder(LOGDIR) then makefolder(LOGDIR) end
local logFile = ("%s/%s_%s.log"):format(LOGDIR, LP.Name, os.date("%Y-%m-%d"))
local lastLog = {}
local function log(...)
	local parts = table.pack(...)
	for i = 1, parts.n do parts[i] = tostring(parts[i]) end
	local msg = table.concat(parts, " ", 1, parts.n):gsub("\n", " | ")
	if QX.count then QX.count(msg) end -- card counters, before the duplicate filter so nothing is missed
	local now = os.clock()
	if lastLog[msg] and now - lastLog[msg] < 60 then return end
	lastLog[msg] = now
	-- logging must never break the caller; if the disk write fails there is nowhere left to report it
	pcall(function()
		if not isfile(logFile) then writefile(logFile, "") end
		appendfile(logFile, ("%s %s\n"):format(os.date("%H:%M:%S"), msg))
	end)
end
log("INFO load", "place", game.PlaceId, "job", game.JobId, "identity", getthreadidentity and getthreadidentity() or "?", "players", #Players:GetPlayers())
if QX.configNote then log(QX.configNote) end

-- Thread identity theory (2026-11-30, from the AA hub): requiring/calling game modules can leave the thread below identity 8, after which
-- Obsidian calls such as Label:SetText fail with "lacking capability Plugin". fixIdentity() restores it; set getgenv().ACXNoIdFix = true to
-- test without it. The identity before/after the first bind is written to the log.
local function fixIdentity()
	if setthreadidentity and not env.ACXNoIdFix then setthreadidentity(8) end
end

local function fetch(file)
	local cache = CACHE .. "/obsidian_" .. (file:gsub("/", "_"))
	for try = 1, 3 do
		local ok, src = pcall(game.HttpGet, game, REPO .. file)
		local fn = ok and type(src) == "string" and loadstring(src)
		if fn then
			if not isfile(cache) then pcall(writefile, cache, src) end
			return fn()
		end
		if try < 3 then task.wait(try * 2) end
	end
	return assert(loadstring(readfile(cache)))() -- shortcut: saved copy is never refreshed; delete AnimeChampionsX/Cache to renew it
end
local Library = fetch("Library.lua") -- Obsidian: fallback window, and its SaveManager still does the saving
local ThemeManager = fetch("addons/ThemeManager.lua")
local SaveManager = fetch("addons/SaveManager.lua")

-- Native window (2026-12-03): the same widget calls drawn with the game's own UI kit (native_ui.luau). Any failure falls back to Obsidian, logged once.
local NATIVE = false
do
	local okn, mk, perr = pcall(function() if not isfile("AnimeChampionsX/native_ui.luau") then return nil end return loadstring(readfile("AnimeChampionsX/native_ui.luau")) end)
	if okn and not mk then log("ERROR native_ui did not load, using Obsidian", tostring(perr)) end
	if getgenv().ACXNoNative then mk = nil end
	if okn and mk then
		local okb, nlib, why = pcall(function() return mk()({ log = log }) end)
		if okb and nlib then
			Library, NATIVE = nlib, true
		else
			log("ERROR native window unavailable, using Obsidian", tostring(okb and why or nlib))
		end
	end
end
-- dark navy panels, light-ish blue accent
if not NATIVE then Library.Scheme.BackgroundColor = Color3.fromRGB(14, 20, 33)
Library.Scheme.MainColor = Color3.fromRGB(22, 31, 49)
Library.Scheme.OutlineColor = Color3.fromRGB(40, 56, 84)
Library.Scheme.AccentColor = Color3.fromRGB(96, 165, 250) end

env.ACXLib = Library -- handle for remote control/testing from the executor
local Options, Toggles = Library.Options, Library.Toggles
-- Saved toggles come back one by one (file order) and many switch a rival off in their OnChanged ("Auto Tower on -> Auto Boss off"); the autosave then kept the wrong result.
-- QX.restoring is true while the saved config loads: QX.off does nothing then, so the file is restored exactly as it was saved. Outside the load it is a plain SetValue(false).
QX.restoring = false
function QX.off(name) local t = Toggles[name] if QX.restoring or not (t and t.Value) then return end t:SetValue(false) end
local alive = true

local function hrp()
	local ch = LP.Character
	return ch and ch:FindFirstChild("HumanoidRootPart")
end

local function tp(cf)
	local h = hrp()
	if not h then return false end
	h.CFrame = cf
	h.AssemblyLinearVelocity = Vector3.zero
	return true
end
-- A script teleport that does not ragdoll the avatar. The plain "root.CFrame = CFrame.new(pos)" hops kept the old velocity and reset the rotation, and the humanoid dropped into
-- FallingDown part-way through the 35-stud hops toward the Spirit User and stayed collapsed for the whole fight (caught live on Lobsterlegs55, 2026-12-02).
function QX.hop(root, pos)
	local hum = root.Parent and root.Parent:FindFirstChildOfClass("Humanoid")
	if hum then
		hum:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
		if hum:GetState() == Enum.HumanoidStateType.FallingDown then hum:ChangeState(Enum.HumanoidStateType.GettingUp) end
	end
	local look = root.CFrame.LookVector
	local flat = Vector3.new(look.X, 0, look.Z)
	root.CFrame = flat.Magnitude > 0.01 and CFrame.lookAt(pos, pos + flat) or CFrame.new(pos) -- facing kept, always upright
	root.AssemblyLinearVelocity = Vector3.zero
	root.AssemblyAngularVelocity = Vector3.zero
end

-- Target priority over any candidate list: { { hp = number, pos = Vector3, ref = any }, ... }. Ties go to the earlier entry.
local PRIORITIES = { "Nearest", "Lowest HP", "Highest HP", "Biggest Group" }
local function pickTarget(list, mode, from)
	local best, bestKey
	for _, t in list do
		local key = mode == "Lowest HP" and t.hp or mode == "Highest HP" and -t.hp or mode == "Biggest Group" and -(t.n or 1) or (t.pos - from).Magnitude
		if not bestKey or key < bestKey then best, bestKey = t, key end
	end
	return best
end
-- Sticky target (2026-11-30, owner saw units run back and forth between two packs): once a pack is being fought it stays the target until it
-- is dead or cannot be reached; only then is a new one picked by priority. canReach(t) -> bool.
local function stickyPick(list, cur, mode, from, canReach)
	if cur then
		for _, t in list do
			if t.ref == cur and canReach(t) then return t end
		end
	end
	return pickTarget(list, mode, from)
end
do -- self-check, runs on every load
	local L = { { hp = 50, pos = Vector3.new(10, 0, 0) }, { hp = 10, pos = Vector3.new(30, 0, 0) }, { hp = 90, pos = Vector3.new(20, 0, 0) } }
	assert(pickTarget(L, "Nearest", Vector3.zero).hp == 50)
	assert(pickTarget(L, "Lowest HP", Vector3.zero).hp == 10)
	assert(pickTarget(L, "Highest HP", Vector3.zero).hp == 90)
	assert(pickTarget({ { hp = 1, n = 2, pos = Vector3.zero }, { hp = 1, n = 5, pos = Vector3.zero } }, "Biggest Group", Vector3.zero).n == 5)
	assert(pickTarget({}, "Nearest", Vector3.zero) == nil)
	local A, B = { hp = 1, pos = Vector3.new(10, 0, 0), ref = "A" }, { hp = 1, pos = Vector3.new(5, 0, 0), ref = "B" }
	local yes = function() return true end
	assert(stickyPick({ A, B }, "A", "Nearest", Vector3.zero, yes) == A) -- B is nearer but A is already being fought
	assert(stickyPick({ B }, "A", "Nearest", Vector3.zero, yes) == B) -- A is dead
	assert(stickyPick({ A, B }, "A", "Nearest", Vector3.zero, function(t) return t ~= A end) == B) -- A unreachable
end

-- Numbered priority list with arrows (same widget as the Anime Adventures hub): type a number or use the arrows to move a row.
-- o.items = { { key, text, icon } ... } in default order; o.get() -> saved keys in priority order; o.set(keys) saves them.
local function rankList(lib, box, id, o)
	if lib.Native then return box:AddRankList(id, o) end
	local S = lib.Scheme
	local byKey = {}
	for _, it in o.items do byKey[it.key] = it end
	local function new(class, props, parent)
		local inst = Instance.new(class)
		for k, v in props do inst[k] = v end
		inst.Parent = parent
		return inst
	end
	local frame = new("Frame", { BackgroundTransparency = 1, Size = UDim2.fromScale(1, 1) })
	new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, frame)
	local rows, L = {}, {}
	local function order()
		local out, seen = {}, {}
		for _, k in o.get() or {} do if byKey[k] and not seen[k] then seen[k] = true out[#out + 1] = k end end
		for _, it in o.items do if not seen[it.key] then out[#out + 1] = it.key end end
		return out
	end
	local function arrow(name, fallback, x, parent)
		local props = { Size = UDim2.fromOffset(22, 22), AnchorPoint = Vector2.new(1, 0.5), Position = UDim2.new(1, x, 0.5, 0) }
		local ic = lib:GetIcon(name)
		local b
		if ic then
			props.ImageColor3 = S.FontColor
			b = lib:CreateIcon(ic, props, true)
		else
			props.Text, props.TextSize, props.BackgroundTransparency, props.TextColor3, props.FontFace = fallback, 14, 1, S.FontColor, S.Font
			b = new("TextButton", props)
		end
		b.Parent = parent
		return b
	end
	local function moveTo(k, to)
		local keys = order()
		to = math.clamp(math.floor(to), 1, #keys)
		if to ~= k then
			table.insert(keys, to, table.remove(keys, k))
			o.set(keys)
		end
		L.refresh()
	end
	local UIS = game:GetService("UserInputService") -- arrow: one step; Shift: five; Ctrl: straight to the top / bottom
	local function move(k, dir)
		local step = 1
		if UIS:IsKeyDown(Enum.KeyCode.LeftShift) or UIS:IsKeyDown(Enum.KeyCode.RightShift) then step = 5 end
		if UIS:IsKeyDown(Enum.KeyCode.LeftControl) or UIS:IsKeyDown(Enum.KeyCode.RightControl) then step = 1e6 end
		moveTo(k, k + dir * step)
	end
	for k, it in o.items do
		local r = { k = k }
		r.frame = new("Frame", { Size = UDim2.new(1, 0, 0, 30), BackgroundColor3 = S.MainColor, LayoutOrder = k }, frame)
		new("UICorner", { CornerRadius = UDim.new(0, 8) }, r.frame)
		r.num = new("TextBox", { Size = UDim2.fromOffset(22, 22), Position = UDim2.new(0, 5, 0.5, -11), BackgroundColor3 = S.OutlineColor, TextColor3 = S.FontColor, TextSize = 13,
			FontFace = S.Font, ClearTextOnFocus = true, PlaceholderText = "", BorderSizePixel = 0 }, r.frame)
		new("UICorner", { CornerRadius = UDim.new(0, 6) }, r.num)
		r.num.FocusLost:Connect(function()
			local n = tonumber(r.num.Text)
			if n and r.k and rows[r.k] == r then moveTo(r.k, n) else L.refresh() end
		end)
		local ic = it.icon and lib:GetIcon(it.icon)
		if ic then
			r.pic = lib:CreateIcon(ic, { Size = UDim2.fromOffset(18, 18), Position = UDim2.new(0, 33, 0.5, -9), ImageColor3 = S.AccentColor })
			r.pic.Parent = r.frame
		end
		local nameX = r.pic and 56 or 36
		r.name = new("TextLabel", { Position = UDim2.fromOffset(nameX, 0), Size = UDim2.new(1, -(nameX + 60), 1, 0), BackgroundTransparency = 1, Text = it.text, TextColor3 = S.FontColor,
			TextSize = 14, TextScaled = true, FontFace = S.Font, TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd }, r.frame)
		new("UITextSizeConstraint", { MaxTextSize = 14, MinTextSize = 9 }, r.name)
		r.up, r.down = arrow("chevron-up", "^", -30, r.frame), arrow("chevron-down", "v", -6, r.frame)
		r.up.MouseButton1Click:Connect(function() move(r.k, -1) end)
		r.down.MouseButton1Click:Connect(function() move(r.k, 1) end)
		rows[k] = r
	end
	function L.refresh()
		local keys = order()
		local n = #keys
		for i, key in keys do
			local r, it = rows[i], byKey[key]
			r.key = key
			r.num.Text = tostring(i)
			r.name.Text = it.text
			if r.pic then
				local ic = it.icon and lib:GetIcon(it.icon)
				if ic then lib:ApplyIcon(r.pic, ic) end
			end
			r.up.Visible, r.down.Visible = i > 1, i < n
		end
	end
	box:AddUIPassthrough(id, { Instance = frame, Height = #o.items * 34 })
	L.refresh()
	return L
end

local Window = Library:CreateWindow({
	Title = "Zeno Hub",
	Footer = "Anime Champions X | per-account config, autosaved",
	ToggleKeybind = Enum.KeyCode.RightControl,
	Center = true,
	AutoShow = false, -- starts hidden (owner 2026-12-03); the launcher button and the P key open it
	Size = UDim2.fromOffset(820, 560),
	CornerRadius = 12,
	Font = Enum.Font.GothamMedium,
	TabButtonsStyle = { Gap = 2, Padding = 6, CornerRadius = 8, Indicator = false, IndicatorWidth = 2, IndicatorHeight = 20 },
	Animations = { ToggleWindow = false, TabSwitch = true, Groupbox = false, Dropdown = true, KeyPicker = false },
})
local Tabs = {
	Farm = Window:AddTab("Farm", "swords"),
	Priority = Window:AddTab("Priority", "list-ordered"),
	Raid = Window:AddTab("Raid", "castle"),
	Tower = Window:AddTab("Tower", "landmark"),
	Party = Window:AddTab("Party", "handshake"),
	Shops = Window:AddTab("Shops", "shopping-cart"),
	Summon = Window:AddTab("Summon", "sparkles"),
	Teams = Window:AddTab("Teams", "users-round"),
	Quests = Window:AddTab("Quests", "scroll"),
	Units = Window:AddTab("Units", "users"),
	Misc = Window:AddTab("Misc", "ellipsis"),
	Discord = Window:AddTab("Discord", "message-square"),
	Settings = Window:AddTab("Settings", "settings"),
}

-- ===== CARD STATUS LINES =====
-- Every feature card shows what it is doing right now plus a few session counters (modelled on BigFroot, owner 2026-12-02). setBit() hands every status text to QX.route, which gives
-- it to the card whose prefix it starts with; QX.count reads the log lines for the counters; QX.refreshCards (1 s loop at the end of the Priority block) writes "off" while the
-- card's toggles are off.
function QX.card(box, key, toggles, prefixes, counters)
	QX.cards[key] = { label = box:AddLabel("off", true), toggles = toggles, prefixes = prefixes, counters = counters, text = "", last = "off" }
end
function QX.route(text)
	text = text:match("^[^\n]*") -- first line only
	for _, c in QX.cards do
		for _, p in c.prefixes do
			if text:sub(1, #p) == p then c.text = text return end
		end
	end
end
function QX.count(msg)
	local st = QX.stats
	local k
	if msg:find("^INFO quest claim ") and msg:find(" true true$") then k = "questClaimed"
	elseif msg:find("^INFO quest mission result ") then k = msg:find(" victory$") and "missionWon" or "missionLost"
	elseif msg:find("^INFO fed ") then k = "fed"
	elseif msg:find("^INFO star%-up ") then k = "starUps"
	elseif msg:find("^INFO boss result ") then k = msg:find("^INFO boss result victory") and "bossWon" or "bossLost"
	elseif msg:find("^INFO raid over handled") then k = "raids"
	elseif msg:find("^INFO party run done") then k = "partyRuns"
	elseif msg:find("^INFO raid shop bought") then k = "shopBuys"
	elseif msg:find("^INFO tower shop bought") then k = "towerShopBuys"
	elseif msg:find("^INFO daily end ") then k = "dailies"
	elseif msg:find("^INFO banner unlock ") and msg:find("unlocked true") then k = "banners"
	end
	if k then
		st[k] = (st[k] or 0) + 1
		pcall(writefile, QX.statsFile, game:GetService("HttpService"):JSONEncode(st))
	end
end
function QX.setLabel(label, text)
	local idBefore = getthreadidentity and getthreadidentity() or "?"
	fixIdentity() -- the same reason as setBit: Label:SetText needs the plugin capability
	local ok, err = xpcall(label.SetText, debug.traceback, label, text)
	if not ok then log("ERROR card label", idBefore, err) end
end
QX.enemies, QX.enemyId = {}, {}
function QX.refreshEnemies() -- the Enemies picker lists the enemies Auto Farm has seen; a saved pick is applied once its enemy shows up (same idea as the Feed lists)
	local g = QX.bind()
	local labels, map = {}, {}
	for id in QX.enemies do
		local label = id
		if g.CD then
			local ok, def = pcall(g.CD.get, id)
			if ok and def and def.displayName then label = def.displayName end
		end
		if map[label] then label ..= " (" .. id .. ")" end
		map[label] = id
		labels[#labels + 1] = label
	end
	table.sort(labels)
	local key = table.concat(labels, ",")
	if key == QX.enemyKey then return end
	QX.enemyKey, QX.enemyId = key, map
	local keep = {}
	for k, on in Options.FarmEnemies.Value do if on and map[k] then keep[k] = true end end
	local want = pendingRestore.FarmEnemies
	if type(want) == "table" then
		local any = false
		for k, on in want do if on and map[k] then keep[k], any = true, true end end
		if any then pendingRestore.FarmEnemies = nil end
	end
	Options.FarmEnemies:SetValues(labels)
	Options.FarmEnemies:SetValue(keep)
end
function QX.refreshCards()
	for _, c in QX.cards do
		local on = false
		for _, t in c.toggles do if Toggles[t] and Toggles[t].Value then on = true end end
		local line = on and (c.text ~= "" and c.text or "on") or "off"
		local cs = c.counters and c.counters() or ""
		local out = cs ~= "" and (line .. "\n" .. cs) or line
		if out ~= c.last then
			c.last = out
			QX.setLabel(c.label, out)
		end
	end
end

-- ===== FARM =====
local main = Tabs.Farm:AddLeftGroupbox("Farm", "swords")
QX.card(main, "farm", { "AutoFarm" }, { "Auto Farm" })
local info = Tabs.Farm:AddRightGroupbox("Status", "info")
local status = info:AddLabel("Auto Farm: off", true)
local raidBusy = false -- true while the raid starter is walking to the pad; the farm must not drag the player away meanwhile
local bits = { farm = "Auto Farm: off", summon = "", claim = "", raid = "" }
local lastStatus = bits.farm
local function setBit(key, text) -- one status box for every feature; only touches the label on change, and never lets a label error stop a loop
	bits[key] = text
	if text ~= "" and QX.route then QX.route(text) end -- and the line of the card the text belongs to
	local out = bits.farm
	if bits.summon ~= "" then out ..= "\n" .. bits.summon end
	if bits.claim ~= "" then out ..= "\n" .. bits.claim end
	if bits.raid ~= "" then out ..= "\n" .. bits.raid end
	if out ~= lastStatus then
		lastStatus = out
		local idBefore = getthreadidentity and getthreadidentity() or "?"
		fixIdentity() -- identity theory: the game's modules run between bind() and here
		local ok, err = xpcall(status.SetText, debug.traceback, status, out) -- was a silent pcall (\"lacking capability Plugin\"); now the error is logged
		if not ok then log("ERROR setText identity", idBefore, "->", getthreadidentity and getthreadidentity() or "?", err) end
	end
end
local function setStatus(text) setBit("farm", text) end
main:AddToggle("AutoFarm", {
	Text = "Auto Farm",
	Tooltip = "Orders your team to attack the best enemy pack, uses abilities, and teleports to enemies that are out of range.",
	Default = false,
	Callback = function(on) if not on then setStatus("Auto Farm: off") end end,
})
main:AddDropdown("Priority", { Text = "Target Priority", Values = PRIORITIES, Default = 1 })
-- emblems and names read from ReplicatedStorage.Config.OverworldMode.Worlds.<id> (emblemImage, displayName) on 2026-12-03
main:AddDropdown("FarmWorld", { Text = "World", Icons = NATIVE and QX.WI or nil, Labels = QX.WL, Values = { "Current World", "alien", "pirate", "ninja", "city", "ant" }, Default = 1 })
main:AddDropdown("FarmEnemies", { Text = "Enemies", Values = {}, Multi = true, Searchable = true, Default = {} })
main:AddToggle("UseAbilities", { Text = "Use Abilities", Default = true })
main:AddToggle("TeleportToEnemies", { Text = "Teleport To Enemies", Default = true })

local OVERWORLD_PLACE = 78266264678775 -- hub + Blue Planet; boss and stage fights run in other place instances
local G = {} -- the game's own modules, each bound on its own (a wrong path logs once and only disables what needs it)
local function bind()
	local RS = game:GetService("ReplicatedStorage")
	local before = getthreadidentity and getthreadidentity() or "?"
	local function need(key, get)
		if G[key] ~= nil then return end
		local ok, res = xpcall(get, debug.traceback)
		if ok then G[key] = res else log("ERROR bind " .. key, res) end
	end
	need("world", function() return require(RS.Shared.ecs.world) end)
	need("C", function() return require(RS.Shared.Components) end)
	need("TU", function() return require(RS.Shared.utils.TeamUtils) end)
	need("Packs", function() return require(RS.Shared.combat.Packs) end)
	need("rep", function() return require(RS.Client.replicator) end)
	need("N", function() return require(RS.Network) end)
	need("Orders", function() return require(RS.Client.services.ClientUnitOrderService) end)
	need("Data", function() return require(RS.Client.services.ClientDataService).GetStore() end)
	need("MAX", function() return require(RS.Config.CombatConfig).ATTACK_ORDER.MAX_DISTANCE end)
	need("CFC", function() return require(RS.Config.ChampionFeedConfig) end)
	need("BR", function() return require(RS.Shared.BannerRules) end)
	need("SS", function() return require(RS.Shared.SummonStand) end)
	need("CLC", function() return require(RS.Shared.ChampionLevelCap) end)
	need("LC", function() return require(RS.Config.LevelConfig) end)
	need("ID", function() return require(RS.Shared.ItemDefs) end)
	need("CR", function() return require(RS.Shared.ChampionRules) end)
	need("CD", function() return require(RS.Shared.CharacterDefs) end)
	need("TD", function() return require(RS.Shared.TraitDefs) end)
	need("TAR", function() return require(RS.Shared.TraitAutoReroll) end) -- the game's own Auto-Reroll pick list (Legendary and up, grouped by rarity)
	need("RC", function() return require(RS.Config.RarityConfig) end)
	need("SR", function() return require(RS.Shared.StatRolls) end) -- stat grades, reroll cost, summarize()
	-- highest raid tier this account has opened (RaidMode.openedTier: stored HighestRaidTier, at least 1). Tiers open one at a time:
	-- clearing the highest opened tier opens the next (RaidMode.tierOpenedBy), and the game has no other cap. Verified 2026-11-30 from the dump.
	need("openedTier", function()
		local CDS, Fusion = require(RS.Client.services.ClientDataService), require(RS.Packages.Fusion)
		return function()
			local v = Fusion.peek(CDS.Fusion.HighestRaidTier)
			return type(v) == "number" and v == v and v < 2147483648 and math.max(math.floor(v), 1) or 1
		end
	end)
	if not G.logged then
		G.logged = true
		log("INFO bind identity before", before, "after require", getthreadidentity and getthreadidentity() or "?", "noIdFix", tostring(env.ACXNoIdFix))
	end
	fixIdentity()
	return G
end
QX.bind = bind -- helpers defined above this point reach bind() through it

local function flatDist(a, b) return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude end
local function packsInRange(list, point, reach)
	local n = 0
	for _, p in list do if flatDist(p.pos, point) <= reach then n += 1 end end
	return n
end
-- the pack position within reach of the target that has the most packs within reach of itself (ties: closest to us)
local function bestSpot(list, target, from, reach)
	local best, bestN, bestD
	for _, c in list do
		if flatDist(c.pos, target.pos) <= reach then
			local n, d = packsInRange(list, c.pos, reach), flatDist(c.pos, from)
			if not best or n > bestN or (n == bestN and d < bestD) then best, bestN, bestD = c.pos, n, d end
		end
	end
	return best, bestN
end

-- the pack position that has the most packs within reach of itself, over every pack (ties: closest to us); returns pos, count
local FS = {} -- Smart Farm helpers in one local (the main chunk is at Luau's 200-locals limit)
function FS.bestSpot(list, from, reach)
	local best, bestN, bestD
	for _, c in list do
		local n, d = packsInRange(list, c.pos, reach), flatDist(c.pos, from)
		if not best or n > bestN or (n == bestN and d < bestD) then best, bestN, bestD = c.pos, n, d end
	end
	return best, bestN or 0
end
do -- self-check
	local P = function(x) return { pos = Vector3.new(x, 0, 0) } end
	local spot, n = FS.bestSpot({ P(0), P(50), P(100), P(1000) }, Vector3.zero, 105)
	assert(n == 3 and spot.X <= 100) -- three packs share a spot; the far one does not count
	assert(select(2, FS.bestSpot({}, Vector3.zero, 105)) == 0)
end

-- how many of my champions are standing / knocked out (the game is hard: units go down and need a moment to recover)
local function teamState(g, me)
	local up, down = 0, 0
	pcall(function()
		for i in g.world:query(g.C.CharacterModel):with(g.C.Team):without(g.C.Dying) do
			if i ~= me and not g.TU.areEntitiesHostile(me, i) and g.Packs.owningPlayer(i) == LP then
				if g.world:has(i, g.C.KnockedOut) then down += 1 else up += 1 end
			end
		end
	end)
	return up, down
end

local curPack -- the pack the team is currently ordered to attack
-- Smart Farm on (read from the toggle each time, never cached: settings applied at load do not run OnChanged, so a cached flag stayed false after every place change): it fights the packs with the least HP first, whatever the Target Priority box says (Nearest locked onto a 100k-HP pack for 47 s)
function FS.priority() return Toggles.SmartFarm and Toggles.SmartFarm.Value and "Lowest HP" or Options.Priority.Value end
-- The farm runs when Auto Farm OR Smart Farm is on, or while a feature says it needs it (FS.need, valid 15 s), unless something paused it (FS.pause).
-- Features never flip the Auto Farm toggle any more: that wrote "on" into the saved settings and made them depend on it (owner 2026-11-30).
FS.needUntil, FS.pausedUntil = 0, 0
function FS.need() FS.needUntil = os.clock() + 15 end
function FS.pause(seconds) FS.pausedUntil = os.clock() + (seconds or 120) end -- a timeout, so an error in the paused action cannot freeze the farm
-- Auto Summon owns the character in the overworld: the farm loop stands down while it runs, and until the team it swapped away is back (QX.summonHoldUntil, 45 s at most)
function FS.summoning() return game.PlaceId == OVERWORLD_PLACE and Toggles.AutoSummon ~= nil and (Toggles.AutoSummon.Value or os.clock() < (QX.summonHoldUntil or 0)) end
function FS.wanted() return os.clock() >= FS.pausedUntil and not FS.summoning() and (Toggles.AutoFarm.Value or (Toggles.SmartFarm and Toggles.SmartFarm.Value) or os.clock() < FS.needUntil) end
-- Auto Quest sets this to { enemyId = "water_kunoichi" } or { element = "Fire" }: packs with a matching enemy are fought first (the rest only when none is around).
-- An enemy's id is its CharacterModel's name and its element comes from CharacterDefs (checked live 2026-11-30: fire_jonin = Fire, snake_ninja = Nature).
local questWant
local questWantMatched = false -- true while at least one pack matches questWant (Auto Quest uses it to know when the guards of a quest item are gone)
local function packMatches(g, pack, want, cen)
	if want.near then return cen ~= nil and (cen - want.near).Magnitude <= (want.radius or 90) end -- a pack near a point (the guards of a quest item)
	for _, m in g.Packs.activeMembers(pack) do
		local model = g.world:get(m, g.C.CharacterModel)
		local nm = typeof(model) == "Instance" and model.Name or nil
		if nm then
			if want.enemyId then
				if nm == want.enemyId then return true end
			elseif want.enemies then
				if want.enemies[nm] then return true end
			elseif want.element and g.CD then
				local ok, def = pcall(g.CD.get, nm)
				if ok and def and def.element == want.element then return true end
			end
		end
	end
	return false
end
local function farmStep()
	if raidBusy then return end
	local g = bind()
	if not (g.world and g.C and g.TU and g.Packs and g.rep and g.N and g.Orders and g.Data and g.MAX) then setStatus("Auto Farm: combat modules missing (see log)") return end
	local root = hrp()
	if not root then return end
	local me
	for i, v in g.world:query(g.C.Player) do if v == LP then me = i break end end
	if not me then return end
	-- Farm tab "Enemies" and "World" (modelled on BigFroot's Auto Farm, owner 2026-12-02): only plain Auto Farm uses them; Smart Farm and the quest/boss/raid jobs pick their own
	QX.farmWant = nil
	local plain = Toggles.AutoFarm.Value and not Toggles.SmartFarm.Value
	local picked = plain and Options.FarmEnemies.Value
	if picked and next(picked) then
		local ids = {}
		for label, on in picked do if on then ids[QX.enemyId[label] or label] = true end end
		if next(ids) then QX.farmWant = { enemies = ids } end
	end
	local fw = Options.FarmWorld.Value
	if plain and fw ~= "Current World" and game.PlaceId == OVERWORLD_PLACE and os.clock() >= FS.needUntil and os.clock() >= (QX.worldTryAt or 0)
		and LP:GetAttribute(require(game:GetService("ReplicatedStorage").Config.OverworldMode).CurrentWorldAttribute) ~= fw then
		QX.worldTryAt = os.clock() + 20
		local okw, errw = pcall(g.N.Overworld_Travel.InvokeServer, g.N.Overworld_Travel, fw)
		log("INFO farm world", fw, tostring(okw), tostring(errw))
		task.wait(4)
		return
	end
	local up, down = teamState(g, me)
	-- Overworld only: in a raid/boss/stage instance fallen units do not come back, so retreating there froze the last unit alive (Killua, 2026-12-01).
	if game.PlaceId == OVERWORLD_PLACE and down > 0 and down >= up then -- most of the team is down: call them back and let them recover instead of feeding them to the next pack
		g.N.RetreatUnits:FireServer()
		setStatus(("Auto Farm: recovering (%d up, %d down)"):format(up, down))
		return
	end
	local list, seen = {}, {}
	for i in g.world:query(g.C.CharacterModel):with(g.C.Targetable, g.C.Team):without(g.C.Sealed) do
		-- in the overworld never pull the world boss by accident (a separate challenge); inside a boss/stage instance fight everything
		local protected = game.PlaceId == OVERWORLD_PLACE and (g.world:has(i, g.C.OverworldBoss) or g.world:has(i, g.C.BossFight))
		if g.TU.areEntitiesHostile(me, i) and not protected then
			local pack = g.Packs.packOf(i)
			if pack and not seen[pack] and g.Packs.isLivePack(pack) then
				seen[pack] = true
				local cen = g.Packs.activeCentroid(pack)
				if cen then
					local hp, n = 0, 0
					for _, m in g.Packs.activeMembers(pack) do
						hp += g.world:get(m, g.C.CurrentHealth) or 0
						n += 1
						local mdl = g.world:get(m, g.C.CharacterModel)
						if typeof(mdl) == "Instance" then QX.enemies[mdl.Name] = true end -- feeds the Enemies picker
					end
					list[#list + 1] = { hp = hp, n = n, pos = cen, ref = pack, match = (questWant ~= nil and packMatches(g, pack, questWant, cen)) or (QX.farmWant ~= nil and packMatches(g, pack, QX.farmWant, cen)) }
				end
			end
		end
	end
	questWantMatched = false
	if questWant or QX.farmWant then
		local wanted = {}
		for _, c in list do if c.match then wanted[#wanted + 1] = c end end
		questWantMatched = #wanted > 0
		if #wanted > 0 then list = wanted end
	end
	local reach = g.MAX - 15 -- flat distance an attack order can cover (the game's limit is 120)
	if Toggles.TeleportToEnemies.Value and #list > 0 then
		-- park where the most packs are in order range (owner 2026-11-30): stay while this spot is nearly as good as the best one, move only for a clear gain
		local gSpot, gN = FS.bestSpot(list, root.Position, reach)
		local here = packsInRange(list, root.Position, reach)
		if gSpot and gN >= here + 2 then
			local away = Vector3.new(root.Position.X - gSpot.X, 0, root.Position.Z - gSpot.Z)
			local back = away.Magnitude > 1 and away.Unit * 12 or Vector3.zero
			tp(CFrame.new(gSpot + back + Vector3.new(0, 4, 0)))
			root = hrp() or root
			curPack = nil
			log(("INFO farm spot moved: packs in reach %d -> %d"):format(here, gN))
		end
	end
	local near = {} -- fight what is already in order range first; the rest only when nothing is
	for _, c in list do if flatDist(c.pos, root.Position) <= reach then near[#near + 1] = c end end
	local t = stickyPick(#near > 0 and near or list, curPack, FS.priority(), root.Position, function(c)
		return Toggles.TeleportToEnemies.Value or flatDist(c.pos, root.Position) <= reach
	end)
	if (t and t.ref) ~= curPack then
		curPack = t and t.ref
		if t then log(("INFO target hp=%d dist=%d packs=%d mode=%s%s"):format(t.hp, flatDist(t.pos, root.Position), #list, FS.priority(), QX.farmWant and (questWantMatched and " want=match" or " want=none") or "")) end
	end
	if t then
		local inRange = flatDist(t.pos, root.Position) <= reach
		if Toggles.TeleportToEnemies.Value then
			-- stand where the target AND the most other packs are within order range; only move if that beats where we are
			local spot, n = bestSpot(list, t, root.Position, reach)
			if spot and (not inRange or n > packsInRange(list, root.Position, reach)) and flatDist(spot, root.Position) > 25 then
				local away = Vector3.new(root.Position.X - spot.X, 0, root.Position.Z - spot.Z)
				local back = away.Magnitude > 1 and away.Unit * 12 or Vector3.zero -- stand just outside the pack, not inside it
				tp(CFrame.new(spot + back + Vector3.new(0, 4, 0)))
				inRange = true
			end
		end
		if inRange then g.N.EngagePack:FireServer(g.rep:get_server_entity(t.ref)) end
	end
	setStatus(("Auto Farm: on\nKills: %s\nEnemy packs: %d"):format(tostring((g.Data:get("Stats") or {}).TotalKills), #list))
end

task.spawn(function()
	while alive do
		if FS.wanted() then -- any feature that needs the farm, Smart Farm or Auto Farm
			local ok, err = xpcall(farmStep, debug.traceback)
			if not ok then log("ERROR farm", err) task.wait(3) end
		end
		task.wait(1)
	end
end)

-- Abilities have their own loop (owner 2026-11-30): they fire whether or not Auto Farm is on.
task.spawn(function()
	waitReady()
	while alive do
		if Toggles.UseAbilities.Value then
			local ok, err = xpcall(function()
				local g = bind()
				if not (g.Data and g.Orders) then return end
				for _, id in g.Data:get("EquippedChampions") or {} do
					if g.Orders.AbilityReady(id) then g.Orders.ActivateAbility(id) end
				end
			end, debug.traceback)
			if not ok then log("ERROR abilities", err) task.wait(3) end
		end
		task.wait(1)
	end
end)

-- ===== AUTO SUMMON =====
-- PullFromBanner works from anywhere and has no reveal animation; the gem budget survives rejoins (saved per account).
local sm = Tabs.Summon:AddLeftGroupbox("Auto Summon", "sparkles")
QX.card(sm, "summon", { "AutoSummon", "AutoUnlockBanners" }, { "Summon", "Unlocking" }, function() return ("Banners unlocked %d"):format(QX.stats.banners or 0) end)
local spentFile = ROOT .. "/summon_spent_" .. LP.UserId .. ".txt"
local spent = tonumber(isfile(spentFile) and readfile(spentFile)) or 0
local pullPrice = 100 -- gems per pull until the first real pull shows the actual price
sm:AddToggle("AutoSummon", {
	Text = "Auto Summon",
	Tooltip = "Summons from anywhere until your gems would drop below the reserve, then switches itself off. With Auto Teams on, it wears the Summon team (Teams tab) meanwhile and puts the previous team back afterwards.",
	Default = false,
})
sm:AddDropdown("SummonBanner", { Text = "Banner", Icons = NATIVE and QX.WI or nil, Labels = { alien = "First King", pirate = "Fire Devil", ninja = "Wood Sage", city = "Solo Hunter", ant = "Ant Invasion" }, Values = { "alien", "pirate", "ninja", "city", "ant" }, Default = 1 })
QX.pityLabel = sm:AddLabel("Pity: loading", true)
task.spawn(function() -- pity counts of the selected banner, from the game's own data (BannerConfig.pityPulls + Data.SummonPity)
	local lastErr
	while task.wait(3) do
		local ok, text = xpcall(function()
			local RS = game:GetService("ReplicatedStorage")
			if setthreadidentity then setthreadidentity(2) end
			local banner = Options.SummonBanner.Value
			local cfg = require(RS.Config.BannerConfig)[banner]
			if not cfg then return "Pity: no banner for this world" end
			local mine = (require(RS.Packages.Fusion).peek(require(RS.Client.services.ClientDataService).Fusion.SummonPity) or {})[banner] or {}
			local parts = {}
			for _, r in { "Legendary", "Mythic", "Secret" } do
				if cfg.pityPulls and cfg.pityPulls[r] then parts[#parts + 1] = ("%s %d/%d"):format(r, mine[r] or 0, cfg.pityPulls[r]) end
			end
			local g = bind()
			local maxP = g.Data and require(RS.Shared.BannerRules).maxPulls(cfg, require(RS.Shared.RepairRules).extraPulls(g.Data:get("Repaired"), g.Data:get("ExtraPulls")))
			return (maxP and ("Max pulls per summon: %d\n"):format(maxP) or "") .. "Pity: " .. table.concat(parts, "  |  ")
		end, debug.traceback)
		if ok then QX.setLabel(QX.pityLabel, text) lastErr = nil
		elseif lastErr ~= text then lastErr = text log("ERROR pity label", text) end
	end
end)
sm:AddDropdown("SummonCount", { Text = "Pulls per summon", Values = { "1", "10", "Max" }, Default = 2 })
sm:AddDropdown("SummonBooster", { Text = "Luck booster", Values = { "None", "luck_booster", "super_luck_booster", "ultra_luck_booster" }, Default = 1 })
sm:AddSlider("GemReserve", { Text = "Keep at least (gems)", Default = 5000, Min = 0, Max = 100000, Rounding = 0 })
sm:AddButton("Reset spent counter", function()
	spent = 0
	pcall(writefile, spentFile, "0")
	setBit("summon", "Summon: counter reset")
end)

local reportSummon -- set by the Discord section: reportSummon(banner, pullResult)
local gemsExpected, pullsSinceSave = nil, 0 -- gems we expect to hold after the last pull (the data store can lag a moment behind the server, so never trust a higher number)
Toggles.AutoSummon:OnChanged(function()
	if not Toggles.AutoSummon.Value then
		gemsExpected = nil
		pcall(writefile, spentFile, tostring(spent))
		QX.summonHoldUntil = (Toggles.TeamsOn and Toggles.TeamsOn.Value) and os.clock() + 45 or 0 -- the team loop ends the hold once the old team is back
	end
end)
task.spawn(function()
	while alive do
		if Toggles.AutoSummon.Value then
			local ok, err = xpcall(function()
				local g = bind()
				if not (g.N and g.Data) then return end
				local banner, count = Options.SummonBanner.Value, tonumber(Options.SummonCount.Value)
					if not count then -- "Max": the game's own cap = banner maxPullCount + upgrades (BannerRules.maxPulls, RepairRules.extraPulls; read 15 on 2026-12-01)
						local okM, m = pcall(function()
							local RS = game:GetService("ReplicatedStorage")
							return require(RS.Shared.BannerRules).maxPulls(require(RS.Config.BannerConfig)[banner], require(RS.Shared.RepairRules).extraPulls(g.Data:get("Repaired"), g.Data:get("ExtraPulls")))
						end)
						count = okM and tonumber(m) or 10
						if not okM then log("ERROR summon max pulls", tostring(m)) end
					end
				if not (g.Data:get("UnlockedBanners") or {})[banner] then
					setBit("summon", "Summon: unlock the " .. banner .. " banner in game first")
					task.wait(1)
					return
				end
				local items = g.Data:get("Items") or {}
				local before = math.min(items.gems or 0, gemsExpected or math.huge)
				local worst = pullPrice * count -- starts at the 100-gem default; replaced by the real price read back after a pull
				if before - worst < Options.GemReserve.Value then
					setBit("summon", "Summon: stopped at the gem reserve")
					Toggles.AutoSummon:SetValue(false)
					return
				end
				local booster = Options.SummonBooster.Value
				if booster == "None" or count ~= 10 or (items[booster] or 0) < 1 then booster = nil end
				local pulled, res = pcall(g.N.PullFromBanner.InvokeServer, g.N.PullFromBanner, banner, count, booster)
				if pulled and res then
					local read = (g.Data:get("Items") or {}).gems or before
					local cost = before - read
					if cost > 0 then pullPrice = cost / count else cost = pullPrice * count end -- data not updated yet: the known price
					gemsExpected = before - cost
					spent += cost
					pullsSinceSave += 1
					if pullsSinceSave >= 10 then pullsSinceSave = 0 pcall(writefile, spentFile, tostring(spent)) end
					setBit("summon", ("Summon: spent %d gems"):format(spent))
					env.ACXLastPull = res -- handle for checking the real answer from the executor
					if reportSummon then task.spawn(reportSummon, banner, res) end
				else
					setBit("summon", "Summon: pull refused")
					log("ERROR summon pull refused", tostring(res))
					task.wait(5) -- a refusal is logged and backed off, never hammered
				end
			end, debug.traceback)
			if not ok then log("ERROR summon", err) task.wait(3) end
			task.wait(0.1) -- the pull already waits for the server's answer; 0.1 s keeps a 10-pull loop from flooding the game with reveal data and lagging it
		else
			task.wait(0.25)
		end
	end
end)

-- ===== AUTO CLAIM =====
local cl = Tabs.Quests:AddLeftGroupbox("Auto Claim", "gift")
QX.card(cl, "claim", { "AutoClaim" }, { "Last claim" })
cl:AddToggle("AutoClaim", {
	Text = "Auto Claim",
	Tooltip = "Every 30 s claims finished quests, Champion Pass rewards, milestones, Index rewards and the daily bonus.",
	Default = true,
})
local function claimAll()
	local g = bind()
	if not (g.N and g.Data) then return end
	local function try(name, ...)
		local r = g.N[name]
		pcall(r.InvokeServer, r, ...)
	end
	try("ClaimAllSeasonPass")
	try("ClaimAllMilestones")
	try("ClaimAllDiscoveries") -- Index (discovery) rewards, Update 1
	try("ClaimDailyBonus")
	for id in g.Data:get("QuestProgress") or {} do -- refused politely until the quest is complete
		try("ClaimQuest", id)
		task.wait(0.3)
	end
	setBit("claim", "Last claim: " .. os.date("%H:%M:%S"))
end
task.spawn(function()
	waitReady()
	while alive do
		if Toggles.AutoClaim.Value then
			local ok, err = xpcall(claimAll, debug.traceback)
			if not ok then log("ERROR claim", err) task.wait(3) end
		end
		task.wait(30)
	end
end)

-- ===== AUTO COLLECT (always on, no toggle: owner, 2026-11-30) =====
-- The client collects a drop within 15-20 studs, or from anywhere once the stage has no enemies left; a drop expires 60 s after it spawns (DropPhysics, 2026-11-30).
-- It then fires Network.ClaimDrop:FireServer(dropId). VERIFIED live 2026-11-30: firing it for a drop 97 studs away paid +546 gold (farm paused, idle delta 0),
-- the same id a second time paid 0 (the server counts each id once; all pieces of a burst share one id). So no walking is needed.
local claimedDrops = {} -- dropId -> os.clock() it was sent
task.spawn(function()
	waitReady()
	while alive do
		local ok, err = xpcall(function()
			local g = bind()
			if not (g.world and g.C and g.C.Drop and g.C.DropInfo and g.N and g.N.ClaimDrop) then return end
			local now = os.clock()
			for _, info in g.world:query(g.C.DropInfo):with(g.C.Drop) do
				if info.id and not claimedDrops[info.id] and now >= info.pickupAt and info.state ~= "collected" then
					claimedDrops[info.id] = now
					g.N.ClaimDrop:FireServer(info.id)
				end
			end
			for id, t in claimedDrops do if now - t > 90 then claimedDrops[id] = nil end end
		end, debug.traceback)
		if not ok then log("ERROR collect", err) task.wait(3) end
		task.wait(0.5)
	end
end)

-- ===== AUTO FEED FRUIT =====
-- Feeds fruit to the chosen champions until they reach the level cap, never more than the game says is needed (ChampionFeedConfig.getFoodCountToCap),
-- cheapest fruit first (lowest max level, as the game sorts them). Call: Network.FeedChampion:InvokeServer(championUid, { [fruitId] = count })
-- (ClientInventoryService, 2026-11-30). Inventory changes are refused inside raids/stages, so it only runs in the overworld.
-- Secret fruit is never used (it is not a world fruit: ItemDefs.getLevelUp ~= nil). UNVERIFIED live: no world fruit was owned when this was written.
local fd = Tabs.Units:AddLeftGroupbox("Auto Feed Fruit", "apple")
QX.card(fd, "feed", { "AutoFeed" }, { "Fed" }, function() return ("Fed %d times"):format(QX.stats.fed or 0) end)
fd:AddToggle("AutoFeed", { Text = "Auto Feed Fruit", Default = false, Tooltip = "Feeds fruit to the champions below until they reach the level cap. Uses only as many fruit as it takes; secret fruit is never used." })
fd:AddDropdown("FeedCap", { Text = "Feed up to", Values = { "Soft cap", "Hard cap" }, Default = 1 })
fd:AddDropdown("FeedUnits", { Text = "Champions", Values = {}, Multi = true, Searchable = true, Default = {} })
fd:AddDropdown("FeedFruit", { Text = "Fruit to use", Values = {}, Multi = true, Searchable = true, Default = {} })
local feedUid, feedFruitId = {}, {} -- dropdown label -> champion uid / fruit id
local function refreshFeedLists()
	local g = bind()
	if not (g.Data and g.ID) then return end
	local labels, seen = {}, {}
	for uid, c in g.Data:get("Champions") or {} do
		local label = ("%s #%s"):format(c.id, uid:sub(-4))
		if seen[label] then label ..= "-" .. #labels end
		seen[label] = true
		feedUid[label] = uid
		labels[#labels + 1] = label
	end
	table.sort(labels)
	local fruit = {}
	for id, n in g.Data:get("Items") or {} do
		if n > 0 and g.ID.getFood(id) and not g.ID.getLevelUp(id) then
			local label = g.ID.get(id).displayName -- the game's own name, e.g. pirate_fruit = "Tide Fruit"
			feedFruitId[label] = id
			fruit[#fruit + 1] = label
		end
	end
	table.sort(fruit)
	for opt, values in { FeedUnits = labels, FeedFruit = fruit } do
		local keep = {}
		for k in Options[opt].Value do if table.find(values, k) then keep[k] = true end end
		local want = pendingRestore[opt] -- the saved picks, applied once the list holds them
		if want and #values > 0 then
			pendingRestore[opt] = nil
			if type(want) == "table" then for k, b in want do if b and table.find(values, k) then keep[k] = true end end end
		end
		Options[opt]:SetValues(values)
		Options[opt]:SetValue(keep)
	end
end
fd:AddButton("Refresh lists", function()
	local ok, err = xpcall(refreshFeedLists, debug.traceback)
	if not ok then log("ERROR feed lists", err) end
end)
local feedBlockedUntil = {} -- [uid .. fruit] = os.clock(); a refusal is logged once and that pair is left alone for 5 minutes
-- feedStep() feeds the champions picked in the dropdown; feedStep(uids, true) is used by Auto Quest to feed a given list (its team) up to the hard cap.
-- Returns true when it fed something.
local function feedStep(autoUnits, hard)
	if game.PlaceId ~= OVERWORLD_PLACE then return false end
	local g = bind()
	if not (g.N and g.Data and g.CFC and g.CLC and g.LC and g.ID) then return false end
	local champs, items = g.Data:get("Champions") or {}, g.Data:get("Items") or {}
	local cleared = g.Data:get("ClearedBosses")
	local cap = (hard or Options.FeedCap.Value == "Hard cap") and g.CLC.hardForCleared(cleared) or g.CLC.forCleared(cleared)
	local wanted = {}
	for label in Options.FeedFruit.Value do wanted[feedFruitId[label] or label] = true end
	local anyWanted = next(wanted) ~= nil
	local targets = {}
	if autoUnits then
		for _, uid in autoUnits do targets[#targets + 1] = { label = tostring(champs[uid] and champs[uid].id or uid), uid = uid } end
	else
		for label in Options.FeedUnits.Value do targets[#targets + 1] = { label = label, uid = feedUid[label] } end
	end
	for _, tg in targets do
		local label, uid = tg.label, tg.uid
		local c = uid and champs[uid]
		if c and g.LC.resolve(c).level < cap then
			local fruit = {}
			for id, n in items do
				if n > 0 and g.ID.getFood(id) and not g.ID.getLevelUp(id) and (not anyWanted or wanted[id]) then fruit[#fruit + 1] = id end
			end
			table.sort(fruit, function(a, b) return g.ID.getFood(a).maxLevel < g.ID.getFood(b).maxLevel end)
			for _, id in fruit do
				local key = uid .. id
				if (feedBlockedUntil[key] or 0) < os.clock() and g.CFC.canUseFood(c, id, cap) then
					local n = math.min(items[id], g.CFC.getFoodCountToCap(c, id, cap))
					if n >= 1 then
						local ok, res = pcall(g.N.FeedChampion.InvokeServer, g.N.FeedChampion, uid, { [id] = n })
						if ok and type(res) == "table" and res.success then
							log(("INFO fed %s %d x %s (level %d, cap %d)"):format(label, n, id, g.LC.resolve(c).level, cap))
							setBit("claim", ("Fed %s with %d %s"):format(label, n, id))
						else
							feedBlockedUntil[key] = os.clock() + 300
							log("ERROR feed refused", label, id, n, ok and (type(res) == "table" and tostring(res.reason) or tostring(res)) or tostring(res))
						end
						return true -- one feed per step, state is re-read next time
					end
				end
			end
		end
	end
	return false
end
-- Auto Quest "Level up a champion with fruit" (event champion_fed): one fruit to the lowest-level champion under the cap, so a benched unit takes it and the team is left alone.
-- Returns ok, reason.
local function questFeedOnce()
	if game.PlaceId ~= OVERWORLD_PLACE then return false, "not in the overworld" end
	local g = bind()
	local champs, items = g.Data:get("Champions") or {}, g.Data:get("Items") or {}
	local cap = g.CLC.forCleared(g.Data:get("ClearedBosses"))
	local pick, pickLevel
	for uid, c in champs do
		local lv = g.LC.resolve(c).level
		if lv < cap and (not pickLevel or lv < pickLevel) then pick, pickLevel = uid, lv end
	end
	if not pick then return false, "no champion under the level cap" end
	local fruit = {}
	for id, n in items do
		if n > 0 and g.ID.getFood(id) and not g.ID.getLevelUp(id) and g.CFC.canUseFood(champs[pick], id, cap) then fruit[#fruit + 1] = id end
	end
	table.sort(fruit, function(a, b) return g.ID.getFood(a).maxLevel < g.ID.getFood(b).maxLevel end)
	if not fruit[1] then return false, "no usable fruit" end
	local ok, res = pcall(g.N.FeedChampion.InvokeServer, g.N.FeedChampion, pick, { [fruit[1]] = 1 })
	if ok and type(res) == "table" then return res.success == true, res.reason end
	return false, res
end
task.spawn(function()
	waitReady()
	local lastList = 0
	while alive do
		if os.clock() - lastList > 20 then
			lastList = os.clock()
			local ok, err = xpcall(refreshFeedLists, debug.traceback)
			if not ok then log("ERROR feed lists", err) end
		end
		if Toggles.AutoFeed.Value then
			local ok, err = xpcall(feedStep, debug.traceback)
			if not ok then log("ERROR feed", err) task.wait(3) end
		end
		task.wait(3)
	end
end)

-- ===== AUTO STAR-UP =====
-- Fuses duplicate champions into one to give it a star (+25% stats per star, max 2, ChampionConfig.MAX_STARS). The game's own helpers decide everything:
-- ChampionRules.autoFill(champions, targetUid, isEquipped, {}) picks the copies (never an equipped champion), ChampionRules.planStarUp(...) says whether they are
-- enough, then Network.FuseChampion:InvokeServer(targetUid, copyUids) (ClientAscendService, 2026-11-30). Needs the Ascension Machine repaired and the overworld
-- (inventory is refused inside raids). The copies are used up, so it is a toggle that is off by default; one fuse per step.
local su = Tabs.Units:AddRightGroupbox("Auto Star-Up", "star")
QX.card(su, "star", { "AutoStarUp" }, { "Star-up" }, function() return ("Star-ups %d"):format(QX.stats.starUps or 0) end)
su:AddToggle("AutoStarUp", { Text = "Auto Star-Up", Default = false, Tooltip = "Fuses duplicate champions into a star (+25% stats each, max 2 stars). The copies are used up. Needs the Ascension Machine." })
su:AddDropdown("StarUpWho", { Text = "Champions", Values = { "Team only", "All champions" }, Default = 1 })
local starBlockedUntil = {}
local function starUpStep(uids)
	if game.PlaceId ~= OVERWORLD_PLACE then return false end
	local g = bind()
	if not (g.N and g.Data and g.CR) then return false end
	if not (g.Data:get("Repaired") or {}).ascension_machine then return false end
	local champs, eq = g.Data:get("Champions") or {}, g.Data:get("EquippedChampions") or {}
	local isEq = function(u) return table.find(eq, u) ~= nil end
	for _, uid in uids do
		local c = champs[uid]
		if c and (starBlockedUntil[uid] or 0) < os.clock() and not g.CR.starUpBlock(c) then
			local copies = g.CR.autoFill(champs, uid, isEq, {})
			local usesShiny -- never burn a shiny as fodder (owner lost one 2026-12-01), whatever the game's autoFill returns
			for _, cu in copies or {} do if champs[cu] and champs[cu].shiny then usesShiny = true break end end
			if usesShiny then
				starBlockedUntil[uid] = os.clock() + 300
				log("ERROR star-up skipped, the copies include a shiny", c.id, uid:sub(-4))
			elseif copies and #copies > 0 and g.CR.planStarUp(champs, uid, copies, isEq) then
				local ok, res = pcall(g.N.FuseChampion.InvokeServer, g.N.FuseChampion, uid, copies)
				if ok and type(res) == "table" and res.success then
					log(("INFO star-up %s #%s stars %d -> %d using %d copies"):format(c.id, uid:sub(-4), c.stars or 0, (c.stars or 0) + 1, #copies))
					setBit("claim", ("Star-up: %s"):format(c.id))
					return true
				end
				starBlockedUntil[uid] = os.clock() + 300
				log("ERROR star-up refused", c.id, ok and (type(res) == "table" and tostring(res.reason) or tostring(res)) or tostring(res))
			end
		end
	end
	return false
end
local function starUpTargets(all)
	local g = bind()
	local list, seen = {}, {}
	for _, uid in g.Data and g.Data:get("EquippedChampions") or {} do list[#list + 1] = uid seen[uid] = true end
	if all then
		for uid in g.Data and g.Data:get("Champions") or {} do if not seen[uid] then list[#list + 1] = uid end end
	end
	return list
end
task.spawn(function()
	waitReady()
	while alive do
		if Toggles.AutoStarUp.Value then
			local ok, err = xpcall(function() starUpStep(starUpTargets(Options.StarUpWho.Value == "All champions")) end, debug.traceback)
			if not ok then log("ERROR star-up", err) task.wait(3) end
		end
		task.wait(1)
	end
end)

-- ===== TRAIT REROLL =====
-- Rerolls one trait slot of one champion until it lands on a wanted trait. Same flow as the game's Trait Machine window (ClientTraitRerollService, dump 2026-12-03):
-- Network.RerollChampionTrait:InvokeServer(uid, slot) -> { success, traitId, reason }, cost TraitDefs.REROLL_COST of TraitDefs.REROLL_CURRENCY (trait_tokens), slot "2" needs 2 stars,
-- needs Repaired.trait_machine. The game only asks "Reroll?" for Mythic+ in its own UI; this loop never rerolls away a wanted trait. Spends tokens, so OFF by default and capped per run.
do -- scoped: the file is at Luau's 200-local limit
local tr = Tabs.Units:AddRightGroupbox("Trait Reroll", "shuffle")
QX.card(tr, "trait", { "AutoTrait" }, { "Trait" }, function() return ("Trait rolls %d"):format(QX.stats.traitRolls or 0) end)
tr:AddToggle("AutoTrait", { Text = "Auto Trait Reroll", Default = false, Tooltip = "Spends 1 trait token per roll until the slot has one of the wanted traits, then stops. Never rerolls away a wanted trait." })
local traitUid, traitId = {}, {} -- dropdown label -> champion uid / trait id
if tr.AddChampionPicker then -- the game's own champion popup; its value is the champion uid
	tr:AddChampionPicker("TraitUnit", { Text = "Champion", Tooltip = "The champion to reroll. Tap its card to change it.", Subtitle = "Select a champion to reroll",
		GetChampion = function(uid) -- the game's unit card is drawn from this
			local g = bind()
			return g.Data and (g.Data:get("Champions") or {})[uid]
		end,
		Describe = function(uid)
		local g = bind()
		local c = g.Data and (g.Data:get("Champions") or {})[uid]
		if not c then return nil end
		local ok, d = pcall(g.CD.get, c.id)
		return ("%s%s"):format(ok and d and d.displayName or c.id, (c.stars or 0) > 0 and (" (%d Stars)"):format(c.stars) or "")
	end })
else
	tr:AddDropdown("TraitUnit", { Text = "Champion", Values = {}, Searchable = true })
end
if tr.AddSlotPicker then -- two tiles that show what each slot holds now
	tr:AddSlotPicker("TraitSlot", { Text = "Slot", Tooltip = "Pick the trait slot to reroll. Slot 2 unlocks at 2 stars.", Describe = function(slot)
		local g = bind()
		local uid = g.Data and (traitUid[Options.TraitUnit.Value] or Options.TraitUnit.Value)
		local c = uid and (g.Data:get("Champions") or {})[uid]
		if not (c and g.TD) then return {} end
		if not g.TD.isSlotUnlocked(c, slot) then return { name = ("Locked: %d Stars"):format(g.TD.getSlotStarRequirement(slot)), locked = true } end
		local id = c.traits and c.traits[slot]
		local d = id and g.TD.tryGet(id)
		return { name = d and d.displayName or "Empty", icon = d and type(d.icon) == "string" and d.icon or nil }
	end })
else
	tr:AddDropdown("TraitSlot", { Text = "Slot", Values = { "Slot 1", "Slot 2" }, Default = 1 })
end
-- Wanted traits: the game's Auto-Reroll popup layout when the native window is on (rarity sections, All ticks), a plain multi list on the Obsidian fallback.
if tr.AddTraitGrid then tr:AddTraitGrid("TraitWant", { Text = "Wanted traits" })
else tr:AddDropdown("TraitWant", { Text = "Wanted traits", Values = {}, Multi = true, Searchable = true, Default = {} }) end
tr:AddSlider("TraitMax", { Text = "Max rolls per run", Default = 100, Min = 0, Max = 5000, Rounding = 0, Tooltip = "0 = unlimited." })
local traitCur = tr:AddLabel("", true)
local function refreshTraitLists()
	local g = bind()
	if not (g.Data and g.TD and g.TAR and g.RC) then return end
	local labels = {}
	for uid, c in g.Data:get("Champions") or {} do
		local label = ("%s #%s"):format(c.id, uid:sub(-4))
		traitUid[label] = uid
		labels[#labels + 1] = label
	end
	table.sort(labels)
	-- the game's own list: Legendary and up, a section per rarity, highest first ("Secret" is shown as Cosmic)
	local groups, flat = {}, {}
	for _, r in g.TAR.rarities() do
		local items = {}
		for _, id in g.TAR.idsOf(r) do
			local d = g.TD.get(id)
			traitId[d.displayName] = id
			flat[#flat + 1] = d.displayName
			items[#items + 1] = { label = d.displayName, icon = type(d.icon) == "string" and d.icon or nil }
		end
		table.insert(groups, 1, { title = g.RC.getDisplayName(r), items = items })
	end
	local want = pendingRestore.TraitWant -- the saved picks, applied once the list holds them
	local unitWant = pendingRestore.TraitUnit
	local cur = Options.TraitUnit.Value
	if unitWant and #labels > 0 then pendingRestore.TraitUnit = nil end
	if Options.TraitUnit.Redraw then -- native picker: the value is a uid
		local units = g.Data:get("Champions") or {}
		local pick = (type(unitWant) == "string" and units[unitWant] and unitWant) or (cur and units[cur] and cur) or traitUid[labels[1]]
		if pick then Options.TraitUnit:SetValue(pick) end
		Options.TraitUnit:Redraw()
	else
		Options.TraitUnit:SetValues(labels)
		local keepUnit = type(unitWant) == "string" and unitWant or (type(cur) == "string" and cur) or nil
		if not (keepUnit and table.find(labels, keepUnit)) then keepUnit = labels[1] end -- never leave the box on the kit placeholder
		if keepUnit then Options.TraitUnit:SetValue(keepUnit) end
	end
	local keep = {}
	for k in Options.TraitWant.Value do if table.find(flat, k) then keep[k] = true end end
	if want and #flat > 0 then
		pendingRestore.TraitWant = nil
		if type(want) == "table" then for k, b in want do if b and table.find(flat, k) then keep[k] = true end end end
	end
	if Options.TraitWant.SetGroups then Options.TraitWant:SetGroups(groups) else Options.TraitWant:SetValues(flat) end
	Options.TraitWant:SetValue(keep)
end
local traitRuns = 0 -- rolls in the current run (reset when the toggle is switched on)
-- The server rate-limits rolls: it answers "Slow down" after roughly 30-40 rolls at ~7 per second (seen live 2026-12-03). That is not a real refusal, so the run
-- pauses, widens the gap between rolls and carries on; it only stops after TRAIT_SLOW_MAX slow-downs in a row with no roll between them.
local TRAIT_SLOW_MAX = 8
local traitGap, traitSlow = 0, 0 -- seconds between rolls, consecutive slow-downs
local traitKey = "" -- what the slot tiles were last painted for
local function traitStop(text) -- the run is over: switch the toggle off and say why
	Toggles.AutoTrait:SetValue(false)
	setBit("claim", "Trait: " .. text)
	log("INFO trait run ended", text)
end
-- traitStep(): one reroll, or a stop. Returns true when it rolled.
local function traitStep()
	if game.PlaceId ~= OVERWORLD_PLACE then return false end
	local g = bind()
	if not (g.N and g.Data and g.TD) then return false end
	if not (g.Data:get("Repaired") or {}).trait_machine then traitStop("repair the Trait Machine first") return false end
	local uid = (traitUid[Options.TraitUnit.Value] or Options.TraitUnit.Value)
	local c = uid and (g.Data:get("Champions") or {})[uid]
	if not c then traitStop("pick a champion") return false end
	local slot = Options.TraitSlot.Value == "Slot 2" and "2" or "1"
	if not g.TD.isSlotUnlocked(c, slot) then traitStop("slot " .. slot .. " is locked, needs 2 stars") return false end
	local wanted, reachable = {}, false
	for label in Options.TraitWant.Value do
		local id = traitId[label]
		if id then wanted[id] = true reachable = reachable or g.TD.meetsRequirements(id, c) end
	end
	if not next(wanted) then traitStop("pick the traits you want") return false end
	if not reachable then traitStop(c.id .. " cannot roll any wanted trait") return false end
	local cur = c.traits and c.traits[slot]
	if cur and wanted[cur] then traitStop("already has " .. g.TD.get(cur).displayName) return false end
	if ((g.Data:get("Items") or {})[g.TD.REROLL_CURRENCY] or 0) < g.TD.REROLL_COST then traitStop("out of trait tokens") return false end
	if Options.TraitMax.Value > 0 and traitRuns >= Options.TraitMax.Value then traitStop("hit the max rolls") return false end
	local ok, res = pcall(g.N.RerollChampionTrait.InvokeServer, g.N.RerollChampionTrait, uid, slot)
	if not (ok and type(res) == "table" and res.success and res.traitId) then
		local why = ok and (type(res) == "table" and tostring(res.reason) or tostring(res)) or tostring(res)
		if why:lower():find("slow down", 1, true) and traitSlow < TRAIT_SLOW_MAX then
			traitSlow += 1
			traitGap = math.min(math.max(traitGap * 1.5, 0.2), 1.5)
			log(("INFO trait slow down %d/%d after %d rolls, pausing, gap now %.2f s"):format(traitSlow, TRAIT_SLOW_MAX, traitRuns, traitGap))
			setBit("claim", "Trait: slowing down")
			task.wait(1.5)
			return false
		end
		traitStop("the server refused")
		log("ERROR trait reroll refused", c.id, slot, why)
		return false
	end
	traitSlow = 0
	traitRuns += 1
	QX.stats.traitRolls = (QX.stats.traitRolls or 0) + 1
	local name = g.TD.get(res.traitId).displayName
	log(("INFO trait roll %d %s #%s slot %s: %s -> %s"):format(traitRuns, c.id, uid:sub(-4), slot, tostring(cur), res.traitId))
	setBit("claim", ("Trait: rolled %s (%d)"):format(name, traitRuns))
	if wanted[res.traitId] then traitStop("got " .. name .. " after " .. traitRuns .. " rolls") end
	return true
end
Toggles.AutoTrait:OnChanged(function() if Toggles.AutoTrait.Value then traitRuns, traitGap, traitSlow = 0, 0, 0 end end)
tr:AddButton("Refresh lists", function()
	local ok, err = xpcall(refreshTraitLists, debug.traceback)
	if not ok then log("ERROR trait lists", err) end
end)
task.spawn(function()
	waitReady()
	local lastList = 0
	while alive do
		if os.clock() - lastList > 20 then
			lastList = os.clock()
			local ok, err = xpcall(refreshTraitLists, debug.traceback)
			if not ok then log("ERROR trait lists", err) end
		end
		local g = bind()
		local uid = (traitUid[Options.TraitUnit.Value] or Options.TraitUnit.Value)
		local c = uid and g.Data and (g.Data:get("Champions") or {})[uid]
		if c and g.TD then
			local text = ("Trait Tokens: %d"):format((g.Data:get("Items") or {})[g.TD.REROLL_CURRENCY] or 0)
			if traitCur.Text ~= text then traitCur:SetText(text) end
		end
		local key = c and table.concat({ uid, tostring(c.traits and c.traits["1"]), tostring(c.traits and c.traits["2"]), tostring(c.stars) }, "|") or ""
		if key ~= traitKey then -- the champion or its traits changed: repaint the slot tiles, and drop a slot that is locked for this champion
			traitKey = key
			if Options.TraitSlot.Redraw then
				Options.TraitSlot:Redraw()
				if Options.TraitSlot.Value == "Slot 2" and c and g.TD and not g.TD.isSlotUnlocked(c, "2") then Options.TraitSlot:SetValue("Slot 1") end
			end
		end
		if Toggles.AutoTrait.Value then
			local ok, err = xpcall(traitStep, debug.traceback)
			if not ok then log("ERROR trait", err) traitStop("error, see the log") task.wait(3) end
			task.wait(traitGap) -- 0 = as fast as the server answers; it only grows after a "Slow down"
		else
			task.wait(1.5)
		end
	end
end)
end

-- ===== STAT REROLL =====
-- Rerolls one champion's three stat grades (Strength / Spirit / Vitality) until all of them reach the wanted grade. Same flow as the game's Stat Reroll window (ClientStatRerollService, live read 2026-12-05):
-- Network.RerollChampionStats:InvokeServer(uid, { lockedStatIds }) -> { success, statRolls, reason }. Cost StatRolls.getRerollCost(#locks) = 1 stat_reroll + 1 stat_lock per locked stat; the server allows 2 locks at most
-- (parseLocks: one stat must stay open). Champion data = c.stat_rolls[statId] = { grade, roll }. Spends items, so OFF by default and capped per run.
do -- scoped: the file is at Luau's 200-local limit
local sr = Tabs.Units:AddRightGroupbox("Stat Reroll", "dices")
QX.card(sr, "stat", { "AutoStat" }, { "Stat" }, function() return ("Stat rolls %d"):format(QX.stats.statRolls or 0) end)
sr:AddToggle("AutoStat", { Text = "Auto Stat Reroll", Default = false, Tooltip = "Stops once every stat hits the wanted grade." })
local statUid = {} -- dropdown label -> champion uid (Obsidian fallback only)
if sr.AddChampionPicker then -- the game's own champion popup; its value is the champion uid
	sr:AddChampionPicker("StatUnit", { Text = "Champion", Subtitle = "Select a champion to reroll",
		GetChampion = function(uid)
			local g = bind()
			return g.Data and (g.Data:get("Champions") or {})[uid]
		end,
		Describe = function(uid)
			local g = bind()
			local c = g.Data and (g.Data:get("Champions") or {})[uid]
			if not c then return nil end
			local ok, d = pcall(g.CD.get, c.id)
			return ("%s%s"):format(ok and d and d.displayName or c.id, (c.stars or 0) > 0 and (" (%d Stars)"):format(c.stars) or "")
		end })
else
	sr:AddDropdown("StatUnit", { Text = "Champion", Values = {}, Searchable = true })
end
sr:AddDropdown("StatLock", { Text = "Locked stats", Values = { "Strength", "Spirit", "Vitality" }, Multi = true, Default = {}, Tooltip = "Up to 2; 1 lock = 1 Stat Lock per roll, 2 = 3." })
sr:AddDropdown("StatGrade", { Text = "Wanted grade", Values = { "B", "A", "S", "SS", "SSS" }, Default = 3, Tooltip = "SS and SSS need 3 stars." })
sr:AddToggle("StatAll", { Text = "Reroll every stat", Default = false, Tooltip = "On: rerolls all stats each time. Off: stats already at the wanted grade are locked (uses Stat Locks)." })
sr:AddSlider("StatMax", { Text = "Max rolls per run", Default = 100, Min = 0, Max = 5000, Rounding = 0, Tooltip = "0 = unlimited." })
local statCur = sr:AddLabel("", true)
local function refreshStatUnit()
	local g = bind()
	if not g.Data then return end
	local units = g.Data:get("Champions") or {}
	local saved, cur = pendingRestore.StatUnit, Options.StatUnit.Value
	if Options.StatUnit.Redraw then -- native picker: the value is a uid
		local pick = (type(saved) == "string" and units[saved] and saved) or (cur and units[cur] and cur) or next(units)
		if saved and next(units) then pendingRestore.StatUnit = nil end
		if pick then Options.StatUnit:SetValue(pick) end
		Options.StatUnit:Redraw()
	else
		local labels = {}
		for uid, c in units do
			local label = ("%s #%s"):format(c.id, uid:sub(-4))
			statUid[label] = uid
			labels[#labels + 1] = label
		end
		table.sort(labels)
		if saved and #labels > 0 then pendingRestore.StatUnit = nil end
		Options.StatUnit:SetValues(labels)
		local keep = type(saved) == "string" and saved or (type(cur) == "string" and cur) or nil
		if not (keep and table.find(labels, keep)) then keep = labels[1] end
		if keep then Options.StatUnit:SetValue(keep) end
	end
end
local statRuns, statGap, statSlow = 0, 0, 0 -- rolls this run, seconds between rolls, consecutive "Slow down"s (same rate limit handling as the trait roll)
local STAT_SLOW_MAX = 8
local statLast = {} -- { uid, r }: the newest statRolls the server returned
local function statStop(text)
	Toggles.AutoStat:SetValue(false)
	setBit("claim", "Stat: " .. text)
	log("INFO stat run ended", text)
end
-- statStep(): one reroll, or a stop. Returns true when it rolled.
local function statStep()
	if game.PlaceId ~= OVERWORLD_PLACE then return false end
	local g = bind()
	if not (g.N and g.Data and g.SR) then return false end
	local uid = statUid[Options.StatUnit.Value] or Options.StatUnit.Value
	local c = uid and (g.Data:get("Champions") or {})[uid]
	if not c then statStop("pick a champion") return false end
	local idx = {} -- grade id -> rank (F lowest)
	for i, gr in g.SR.grades() do idx[gr.id] = i end
	local gradeId = Options.StatGrade.Value
	local want = idx[gradeId]
	if idx[g.SR.getMaxGrade(c.stars).id] < want then statStop(("%d stars cannot roll grade %s"):format(c.stars or 0, gradeId)) return false end
	local locks = {}
	for label, on in Options.StatLock.Value do if on then locks[#locks + 1] = label:lower() end end -- the stat ids are the lower-case names
	table.sort(locks)
	if #locks > 2 then statStop("lock 2 stats at most") return false end
	local manual = #locks > 0
	local rolls = statLast.uid == uid and statLast.r or c.stat_rolls -- the last answer is fresher than the data store right after a roll
	local function allWanted(r) -- every stat at the wanted grade or better
		for _, s in g.SR.stats() do
			local v = r and r[s.id]
			if not (v and idx[v.grade] >= want) then return false end
		end
		return true
	end
	if allWanted(rolls) then statStop("already all " .. gradeId .. " or better") return false end
	if not manual and not Toggles.StatAll.Value and rolls then -- nothing picked and "Reroll every stat" is off: lock the stats that already meet the grade (at most 2 can, or the run would be over)
		for _, s in g.SR.stats() do
			local v = rolls[s.id]
			if v and idx[v.grade] >= want then locks[#locks + 1] = s.id end
		end
		table.sort(locks)
	end
	for _, id in locks do
		local v = rolls and rolls[id]
		if not v then statStop("roll the champion once in the game first") return false end
		if idx[v.grade] < want then statStop("a locked stat is below " .. gradeId) return false end -- it keeps its grade, so the run could never finish
	end
	local items = g.Data:get("Items") or {}
	for item, n in g.SR.getRerollCost(#locks) do
		if (items[item] or 0) < n then statStop("out of " .. g.ID.get(item).displayName .. "s") return false end
	end
	if Options.StatMax.Value > 0 and statRuns >= Options.StatMax.Value then statStop("hit the max rolls") return false end
	local ok, res = pcall(g.N.RerollChampionStats.InvokeServer, g.N.RerollChampionStats, uid, locks)
	if not (ok and type(res) == "table" and res.success and res.statRolls) then
		local why = ok and (type(res) == "table" and tostring(res.reason) or tostring(res)) or tostring(res)
		if why:lower():find("slow down", 1, true) and statSlow < STAT_SLOW_MAX then
			statSlow += 1
			statGap = math.min(math.max(statGap * 1.5, 0.2), 1.5)
			log(("INFO stat slow down %d/%d after %d rolls, pausing, gap now %.2f s"):format(statSlow, STAT_SLOW_MAX, statRuns, statGap))
			setBit("claim", "Stat: slowing down")
			task.wait(1.5)
			return false
		end
		statStop("the server refused")
		log("ERROR stat reroll refused", c.id, table.concat(locks, ","), why)
		return false
	end
	statSlow = 0
	statLast.uid, statLast.r = uid, res.statRolls
	statRuns += 1
	QX.stats.statRolls = (QX.stats.statRolls or 0) + 1
	local summary = g.SR.summarize(res.statRolls)
	log(("INFO stat roll %d %s #%s locks [%s]: %s"):format(statRuns, c.id, uid:sub(-4), table.concat(locks, ","), summary))
	setBit("claim", ("Stat: rolled %s (%d)"):format(summary, statRuns))
	if allWanted(res.statRolls) then statStop("got " .. summary .. " after " .. statRuns .. " rolls") end
	return true
end
Toggles.AutoStat:OnChanged(function() if Toggles.AutoStat.Value then statRuns, statGap, statSlow = 0, 0, 0 statLast.uid = nil end end)
task.spawn(function()
	waitReady()
	local lastList = 0
	while alive do
		if os.clock() - lastList > 20 then
			lastList = os.clock()
			local ok, err = xpcall(refreshStatUnit, debug.traceback)
			if not ok then log("ERROR stat lists", err) end
		end
		local g = bind()
		local uid = statUid[Options.StatUnit.Value] or Options.StatUnit.Value
		local c = uid and g.Data and (g.Data:get("Champions") or {})[uid]
		if c and g.SR then
			local items = g.Data:get("Items") or {}
			local text = ("Stat Rerolls: %d | Stat Locks: %d\n%s"):format(items.stat_reroll or 0, items.stat_lock or 0, c.stat_rolls and g.SR.summarize(c.stat_rolls) or "no stats rolled yet")
			if statCur.Text ~= text then statCur:SetText(text) end
		end
		if Toggles.AutoStat.Value then
			local ok, err = xpcall(statStep, debug.traceback)
			if not ok then log("ERROR stat", err) statStop("error, see the log") task.wait(3) end
			task.wait(statGap)
		else
			task.wait(1.5)
		end
	end
end)
end

-- ===== RAID CARDS =====
-- Between raid stages the game offers 2-3 boon cards (RaidRun.getBoon). Priority slot 1 is preferred over slot 2, and so on; if none of
-- the offered cards is on the list the first one is taken. The vote is followed by "ready for the next stage".
local CARD_ITEMS = { -- default priority = this order
	{ key = "second_wind", text = "Second Wind", icon = "heart-pulse" }, { key = "mend", text = "Mend", icon = "heart" },
	{ key = "triage", text = "Triage", icon = "cross" }, { key = "elemental_fury", text = "Elemental Fury", icon = "flame" },
	{ key = "giant_slayer", text = "Giant Slayer", icon = "swords" }, { key = "overload", text = "Overload", icon = "zap" },
	{ key = "finisher", text = "Finisher", icon = "axe" }, { key = "killer_instinct", text = "Killer Instinct", icon = "crosshair" },
	{ key = "showdown", text = "Showdown", icon = "trophy" }, { key = "deadeye", text = "Deadeye", icon = "target" },
	{ key = "shatter", text = "Shatter", icon = "hammer" }, { key = "behind_the_shield", text = "Behind the Shield", icon = "shield-check" },
	{ key = "hold_the_line", text = "Hold the Line", icon = "shield" }, { key = "double_dose", text = "Double Dose", icon = "skull" },
	{ key = "no_respite", text = "No Respite", icon = "hourglass" }, { key = "quickcast", text = "Quickcast", icon = "wand-sparkles" },
	{ key = "grievous_wounds", text = "Grievous Wounds", icon = "heart-crack" }, { key = "antidote", text = "Antidote", icon = "syringe" },
	{ key = "steady_footing", text = "Steady Footing", icon = "footprints" },
}
local cardFile = ROOT .. "/cardorder_" .. LP.UserId .. ".txt" -- the order is saved per account next to the settings
local cardOrder = {}
if isfile(cardFile) then for id in readfile(cardFile):gmatch("[^,]+") do cardOrder[#cardOrder + 1] = id end end

local rd = Tabs.Raid:AddLeftGroupbox("Raid Cards", "castle")
rd:AddToggle("AutoCards", { Text = "Auto Pick Raid Cards", Default = true })
local cardBox = Tabs.Raid:AddRightGroupbox("Card Priority", "list-ordered")
cardBox:AddLabel("Top card is taken first. If none of the offered cards is listed, the first offered card is used.", true)
rankList(Library, cardBox, "CardPriorityList", {
	items = CARD_ITEMS,
	get = function() return cardOrder end,
	set = function(keys)
		cardOrder = keys
		pcall(writefile, cardFile, table.concat(keys, ","))
	end,
})

local votedAt
task.spawn(function()
	while alive do
		if Toggles.AutoCards.Value then
			local ok, err = xpcall(function()
				local RS = game:GetService("ReplicatedStorage")
				local g = bind()
				if not g.N then return end
				local im = require(RS.Packages.Fusion).peek(require(RS.Client.services.ClientUIService.UIGlobals).RaidIntermission)
				fixIdentity()
				if type(im) == "string" then -- the game keeps it as a JSON string
					local decoded, data = pcall(game:GetService("HttpService").JSONDecode, game:GetService("HttpService"), im)
					if not decoded then log("ERROR cards json", data) end
					im = decoded and data or nil
				end
				if type(im) == "table" and im.cards and im.startedAt ~= votedAt then
					votedAt = im.startedAt
					local rank = {}
					for i, id in cardOrder do rank[id] = i end
					for i, it in CARD_ITEMS do rank[it.key] = rank[it.key] or (100 + i) end -- unsaved cards fall back to the default order
					local best, bestRank = im.cards[1], math.huge
					for _, id in im.cards do
						local r = rank[id] or 1e9
						if r < bestRank then best, bestRank = id, r end
					end
					log("INFO cards offered", table.concat(im.cards, ","), "voted", best)
					g.N.Raid_VoteCard:FireServer(best)
					task.wait(1.5)
					g.N.Raid_ReadyNextStage:FireServer()
				elseif type(im) == "table" and im.startedAt == votedAt then
					g.N.Raid_ReadyNextStage:FireServer() -- keep readying until the next stage actually starts
				end
			end, debug.traceback)
			if not ok then log("ERROR cards", err) task.wait(3) end
		end
		task.wait(1)
	end
end)

-- ===== RAID SHOP =====
-- The Raid Merchant (Config.MerchantCatalog "RaidMerchant", paid in raid medals) is bought exactly as ClientMerchantService does:
-- Network.PurchaseMerchantOffer:InvokeServer("RaidMerchant", offerIndex, quantity), after the client-side checks (world unlocked, weekly limit left, enough
-- medals, quantity a multiple of the pack size, at most 99 packs). Live offers 2026-12-01: 1 trait_tokens 10, 2 secret_fruit 500 (5/week), 3 luck_booster 100,
-- 4 shiny_token 1000 (3/week, needs the City world); the offers are always read from the live catalog.
-- One builder for every merchant that sells for an item currency (Raid Merchant: raid medals, Tower Merchant: tower coins); same catalog, same purchase call.
local function makeShop(SHOP_ID, tab, title, toggleId, itemsId, coinName, statKey, tip)
local logName = title:lower()
local shopLabel = {} -- dropdown text -> item id
local shopValues = {}
do
	local ok, offers = pcall(function() return require(game:GetService("ReplicatedStorage").Config.MerchantCatalog).get(SHOP_ID).offers end)
	if not ok then log("ERROR " .. logName .. " catalog", offers) offers = {} end
	for _, o in offers do
		local name = o.itemId:gsub("_", " "):gsub("(%a)(%w*)", function(a, b) return a:upper() .. b end)
		local text = ("%s (%d %s%s)"):format(name, o.price, coinName, o.weeklyLimit and (", " .. o.weeklyLimit .. "/week") or "")
		shopValues[#shopValues + 1] = text
		shopLabel[text] = o.itemId
	end
end
local shopBox = Tabs[tab]:AddLeftGroupbox(title, "shopping-cart")
QX.card(shopBox, statKey, { toggleId }, {}, function() return ("Bought %d times"):format(QX.stats[statKey .. "Buys"] or 0) end)
shopBox:AddToggle(toggleId, { Text = "Auto Buy " .. title, Default = false, Tooltip = tip })
shopBox:AddDropdown(itemsId, { Text = "Items to buy", Values = shopValues, Multi = true, Default = {} })
local shopBlocked = {} -- item id -> os.clock() until which a refused offer is left alone (never hammer the server)
task.spawn(function()
	while alive do
		if Toggles[toggleId].Value then
			local ok, err = xpcall(function()
				local g = bind()
				if not g.N then return end
				local chosen = {}
				for label in Options[itemsId].Value do if shopLabel[label] then chosen[shopLabel[label]] = true end end
				if next(chosen) == nil then return end
				local RS = game:GetService("ReplicatedStorage")
				local F = require(RS.Packages.Fusion)
				local Data = require(RS.Client.services.ClientDataService).Fusion
				local MC = require(RS.Config.MerchantCatalog)
				local week = require(RS.Config.Quests).dailyWeekOf(workspace:GetServerTimeNow())
				fixIdentity()
				local shop = MC.get(SHOP_ID)
				local medals = (F.peek(Data.Items) or {})[shop.currencyId] or 0
				local buys, cleared = F.peek(Data.MerchantWeeklyBuys) or {}, F.peek(Data.ClearedBosses)
				local order = {}
				for i, o in shop.offers do if chosen[o.itemId] then order[#order + 1] = i end end
				table.sort(order, function(a, b) -- weekly-limited offers first, so the unlimited ones cannot eat their medals
					local la, lb = shop.offers[a].weeklyLimit ~= nil, shop.offers[b].weeklyLimit ~= nil
					if la ~= lb then return la end
					return a < b
				end)
				for _, i in order do
					local o = shop.offers[i]
					if (shopBlocked[o.itemId] or 0) > os.clock() or not MC.isOfferUnlocked(o, cleared) then continue end
					local pack = MC.getPackSize(o)
					local left = MC.weeklyLeft(o, buys[MC.weeklyKey(SHOP_ID, o.itemId)], week)
					local packs = math.min(math.floor(medals / o.price), left and left // pack or 99, 99)
					if packs < 1 then continue end
					local qty = packs * pack
					local price = MC.getTotalPrice(o, qty)
					local sok, res = pcall(g.N.PurchaseMerchantOffer.InvokeServer, g.N.PurchaseMerchantOffer, SHOP_ID, i, qty)
					if sok and res == true then
						medals -= price
						log("INFO " .. logName .. " bought", o.itemId, "x" .. qty, "for", price, coinName .. " left", medals)
					else
						shopBlocked[o.itemId] = os.clock() + 600
						log("ERROR " .. logName .. " refused", o.itemId, "x" .. qty, "ok", tostring(sok), "result", tostring(res), "- waiting 10 min")
					end
					task.wait(1)
				end
			end, debug.traceback)
			if not ok then log("ERROR " .. logName, err) task.wait(30) end
		end
		task.wait(20)
	end
end)
end
makeShop("RaidMerchant", "Shops", "Raid Shop", "AutoBuyRaidShop", "RaidShopItems", "medals", "shop", "Spends your raid medals on the items picked below, again and again, as soon as you can afford them. Items with a weekly limit are bought first.")
makeShop("TowerMerchant", "Shops", "Tower Shop", "AutoBuyTowerShop", "TowerShopItems", "coins", "towerShop", "Spends your Tower Coins on the items picked below, again and again, as soon as you can afford them.")

-- ===== DISCORD WEBHOOK =====
-- Posts an embed after every raid and boss, in the style of the Anime Adventures hub report: author line, "Victory - <title>", a stats line, Rewards/Drops from the
-- AwardDrops remote, Balances, footer. The URL is typed by the player into the box below and is saved only in the per-account settings in the executor workspace;
-- it is never part of the script. Needs the executor's request(); only discord.com / discordapp.com webhook URLs (or http://127.0.0.1 for testing) are accepted.
local wh = Tabs.Discord:AddLeftGroupbox("Webhook", "message-square")
wh:AddToggle("WebhookOn", { Text = "Send results to Discord", Default = false })
wh:AddInput("WebhookUrl", { Text = "Webhook URL", Default = "", Placeholder = "https://discord.com/api/webhooks/...", Finished = true })
local function validWebhook(url)
	return type(url) == "string" and (url:match("^https://[%w%.]*discord%.com/api/webhooks/%d+/[%w_%-]+") ~= nil
		or url:match("^https://[%w%.]*discordapp%.com/api/webhooks/%d+/[%w_%-]+") ~= nil or url:match("^http://127%.0%.0%.1[:/]") ~= nil)
end
local function commas(n)
	local str = tostring(math.floor(n + 0.5))
	local out = str:reverse():gsub("(%d%d%d)", "%1,"):reverse()
	return (out:gsub("^,", ""))
end
local function short(n) -- 19.0M style for big numbers
	if n >= 1e9 then return ("%.1fB"):format(n / 1e9) elseif n >= 1e6 then return ("%.1fM"):format(n / 1e6) elseif n >= 1e4 then return ("%.1fK"):format(n / 1e3) end
	return commas(n)
end
local runDrops, lastOutcome, runStart = {}, nil, nil -- AwardDrops since the last report, newest outcome banner, stats at the start of the run
local resultsOver = false -- MatchResults_Snapshot says the run is decided; arrives ~0.1 s before the Return button shows (probe 2026-11-30), long before the banner ends
local function snapshot()
	local g = bind()
	local st = g.Data and g.Data:get("Stats") or {}
	return { kills = st.TotalKills or 0, damage = st.TotalDamageDealt or 0, t = os.clock() }
end
task.spawn(function()
	waitReady()
	local g = bind()
	runStart = snapshot()
	local drops = g.N and g.N.AwardDrops
	if drops then
		drops.OnClientEvent:Connect(function(list)
			if type(list) ~= "table" then return end
			for _, d in list do
				if type(d) == "table" and d.dropType == "item" and d.itemId then runDrops[d.itemId] = (runDrops[d.itemId] or 0) + (d.amount or 0) end
			end
		end)
	end
	local outcome = g.N and g.N.MatchResults_OutcomeBanner
	if outcome then outcome.OnClientEvent:Connect(function(kind) lastOutcome = tostring(kind) QX.outcomeAt = os.clock() end) end
	local snap = g.N and g.N.MatchResults_Snapshot
	if snap then snap.OnClientEvent:Connect(function(s)
		resultsOver = type(s) == "table" and s.status ~= nil and s.status ~= "ongoing"
		if type(s) == "table" and s.activityId then QX.lastActivity = s.activityId end -- "tower_infinite/59": the floor the tower report shows
		if resultsOver and not lastOutcome then lastOutcome = tostring(s.status) QX.outcomeAt = os.clock() end
	end) end
end)
-- the executor's request() double-encodes non-ASCII bodies (found 2026-11-30: "·" arrived as "Â·"), so every such character is sent as a \uXXXX escape
local function asciiJson(json)
	return (json:gsub("[\194-\244][\128-\191]*", function(ch)
		local ok, cp = pcall(utf8.codepoint, ch)
		if not ok then return "?" end
		if cp >= 0x10000 then
			cp -= 0x10000
			return ("\\u%04x\\u%04x"):format(0xD800 + cp // 1024, 0xDC00 + cp % 1024)
		end
		return ("\\u%04x"):format(cp)
	end))
end
local function sendWebhook(payload)
	local url = Options.WebhookUrl.Value
	local req = request or http_request
	if not req then log("ERROR webhook: this executor has no request()") return end
	local ok, res = pcall(req, { Url = url, Method = "POST", Headers = { ["Content-Type"] = "application/json" }, Body = asciiJson(game:GetService("HttpService"):JSONEncode(payload)) })
	if not ok then log("ERROR webhook request", res) return end
	if not (res.Success or res.StatusCode == 204 or res.StatusCode == 200) then log("ERROR webhook refused", res.StatusCode, tostring(res.Body):sub(1, 120)) end
end
-- kind "Raid" | "Boss"; title e.g. "Marines (Tier 1)"; stage e.g. "Stage 3"; victory true/false/nil (unknown)
local function reportRun(kind, title, stage, victory)
	if not Toggles.WebhookOn.Value then return end
	if not validWebhook(Options.WebhookUrl.Value) then log("ERROR webhook: the URL is not a Discord webhook") return end
	local g = bind()
	local ok, err = xpcall(function()
		local now = snapshot()
		local start = runStart or now
		local elapsed = math.max(0, now.t - start.t)
		local names = function(id) local d = g.ID and g.ID.get(id) return d and d.displayName or id end
		local dropList = {}
		for id, n in runDrops do dropList[#dropList + 1] = ("%s **x%s**"):format(names(id), commas(n)) end
		table.sort(dropList)
		runDrops = {}
		runStart = now
		local items = g.Data and g.Data:get("Items") or {}
		local bal = {}
		for _, id in { "gems", "gold", "raid_medal", "challenge_key", "voucher", "comet_shard", "trait_tokens" } do
			if items[id] ~= nil then bal[#bal + 1] = ("%s **%s**"):format(names(id), commas(items[id])) end
		end
		local won = victory == true
		local line = ("**%s Run** · %s · %d:%02d · %s kills · %s damage"):format(kind, stage ~= "" and stage or "-", elapsed // 60, elapsed % 60, commas(now.kills - start.kills), short(now.damage - start.damage))
		sendWebhook({
			username = "Zeno Hub",
			embeds = { {
				author = { name = "Anime Champions X" },
				title = (victory == nil and "Finished" or (won and "Victory" or "Defeat")) .. " - " .. title,
				description = line,
				color = victory == nil and 0x5865F2 or (won and 0x2ECC71 or 0xE74C3C),
				fields = {
					{ name = "Drops", value = #dropList > 0 and table.concat(dropList, "\n") or "None" },
					{ name = "Balances", value = #bal > 0 and table.concat(bal, "\n") or "-" }, -- one resource per line (owner)
				},
				footer = { text = LP.Name .. " · Zeno Hub" },
				timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
			} },
		})
	end, debug.traceback)
	if not ok then log("ERROR webhook report", err) end
end
env.ACXReport = reportRun -- handle for testing from the executor
wh:AddButton("Send test", function()
	if not validWebhook(Options.WebhookUrl.Value) then Library:Notify("Paste a Discord webhook URL first.") return end
	local prev = Toggles.WebhookOn.Value
	Toggles.WebhookOn:SetValue(true)
	task.spawn(function() reportRun("Test", "Zeno Hub test", "Stage 1", true) Toggles.WebhookOn:SetValue(prev) end)
end)

-- Summon alerts: every champion a pull gives in the chosen rarities (and every shiny), with its details. The pull answer is { results = { { championData = { id, shiny, ... } } } }
-- (ClientBannerService.order_reveal_results); rarity, class and element come from CharacterDefs, the display name of a rarity from RarityConfig ("Secret" shows as "Cosmic").
-- UNVERIFIED live: the extra fields of championData (stat_rolls, traits); they are shown only when present. Embeds are batched (10 per message, 1.2 s apart) so a fast Auto Summon cannot trip Discord's rate limit.
local sw = Tabs.Discord:AddRightGroupbox("Summon alerts", "sparkles")
sw:AddToggle("SummonWebhook", { Text = "Send summons to Discord", Default = false })
sw:AddDropdown("SummonWebhookRarities", { Text = "Rarities", Values = { "Common", "Rare", "Epic", "Legendary", "Mythic", "Cosmic" }, Multi = true, Default = {} })
Options.SummonWebhookRarities:SetValue({ Legendary = true, Mythic = true, Cosmic = true })
local RARITY_COLOR = { Common = 0x95A5A6, Rare = 0x3498DB, Epic = 0x9B59B6, Legendary = 0xF1C40F, Mythic = 0xE74C3C, Cosmic = 0x00E5FF }
local summonQueue = {}
local function summonEmbed(banner, cd, def, rarity, shiny)
	local rolls = {}
	if type(cd.stat_rolls) == "table" then
		for _, stat in { "vitality", "spirit", "strength" } do
			local r = cd.stat_rolls[stat]
			if type(r) == "table" and r.grade then rolls[#rolls + 1] = ("%s **%s**"):format(stat:sub(1, 1):upper() .. stat:sub(2), tostring(r.grade)) end
		end
	end
	local traits = {}
	if type(cd.traits) == "table" then for k, v in cd.traits do traits[#traits + 1] = tostring(type(k) == "string" and k or v) end end
	local fields = { { name = "Details", value = ("Banner **%s** · Class **%s** · Element **%s**"):format(banner, tostring(def.class or "?"), tostring(def.element or "?")) } }
	if #rolls > 0 then fields[#fields + 1] = { name = "Stat grades", value = table.concat(rolls, " · ") } end
	if #traits > 0 then fields[#fields + 1] = { name = "Traits", value = table.concat(traits, ", ") } end
	return {
		author = { name = "Anime Champions X · Summon" },
		title = (shiny and "★ Shiny " or "") .. rarity .. " - " .. tostring(def.displayName or cd.id),
		color = shiny and 0xFFD700 or (RARITY_COLOR[rarity] or 0x5865F2),
		fields = fields,
		footer = { text = LP.Name .. " · Zeno Hub" },
		timestamp = os.date("!%Y-%m-%dT%H:%M:%SZ"),
	}
end
reportSummon = function(banner, res)
	if not (Toggles.SummonWebhook.Value and validWebhook(Options.WebhookUrl.Value)) or type(res) ~= "table" then return end
	local ok, err = xpcall(function()
		local RS = game:GetService("ReplicatedStorage")
		local CD, RC = require(RS.Shared.CharacterDefs), require(RS.Config.RarityConfig)
		local chosen = Options.SummonWebhookRarities.Value
		for _, r in res.results or {} do
			local cd = r.championData
			local def = cd and CD.get(cd.id)
			if def then
				local rarity = RC.getDisplayName(def.rarity)
				local shiny = cd.shiny == true
				if chosen[rarity] then summonQueue[#summonQueue + 1] = summonEmbed(banner, cd, def, rarity, shiny) end -- a shiny is marked with a star, and only sent when its rarity is chosen (owner)
			end
		end
	end, debug.traceback)
	if not ok then log("ERROR summon webhook", err) end
end
task.spawn(function()
	while alive do
		if #summonQueue > 0 then
			local batch = {}
			while #summonQueue > 0 and #batch < 10 do batch[#batch + 1] = table.remove(summonQueue, 1) end
			local ok, err = xpcall(sendWebhook, debug.traceback, { username = "Zeno Hub", embeds = batch })
			if not ok then log("ERROR summon webhook send", err) end
			task.wait(1.2)
		else
			task.wait(0.25)
		end
	end
end)
sw:AddButton("Send test summon", function()
	if not validWebhook(Options.WebhookUrl.Value) then Library:Notify("Paste a Discord webhook URL first.") return end
	local g = bind()
	local champs = g.Data and g.Data:get("Champions") or {}
	local _, cd = next(champs)
	if not cd then return end
	local prevOn = Toggles.SummonWebhook.Value
	Toggles.SummonWebhook:SetValue(true)
	local prevSel = table.clone(Options.SummonWebhookRarities.Value)
	local CDefs, RC = require(game:GetService("ReplicatedStorage").Shared.CharacterDefs), require(game:GetService("ReplicatedStorage").Config.RarityConfig)
	Options.SummonWebhookRarities:SetValue({ [RC.getDisplayName(CDefs.get(cd.id).rarity)] = true })
	reportSummon("test", { results = { { championData = cd } } })
	Options.SummonWebhookRarities:SetValue(prevSel)
	Toggles.SummonWebhook:SetValue(prevOn)
end)

-- ===== AUTO RAID =====
-- Start = the same two calls the game's Raids window makes (recorded from a real start): Lobby_SetChosenChallenge(raid, tier) then
-- Lobby_SetReady(true, teamSlot). The game equips that saved team slot itself. Inside the raid the farm fights and the card list votes; after the
-- boss the free chest is opened (OpenChest(ChestId)) and "Return" is pressed.
local RAID_PLACE = 79755351995296

-- Chests after a raid or a boss (tags/Chest.lua, 2026-11-30): the small chest has no LockKeyItemId; the big one has it and needs one of that item
-- (or the player is on its LockFreeUserIds list). The small chest is always opened; the big chest only when OpenBigChest is on and a key is held.
local function claimChests(g) -- returns how many chests were handled (opened, or deliberately left closed)
	local handled = 0
	QX.chestSeen = QX.chestSeen or {} -- chest ids are one per run (log 2026-12-04); a replay on the same server still has the old chest tagged
	for _, c in game:GetService("CollectionService"):GetTagged("Chest") do
		local id, keyItem = c:GetAttribute("ChestId"), c:GetAttribute("LockKeyItemId")
		if id and QX.chestSeen[id] then id = nil end
		if id then handled += 1 QX.chestSeen[id] = true end
		if id and type(keyItem) ~= "string" then
			log("INFO chest opened (small)", id)
			g.N.OpenChest:FireServer(id)
		elseif id then
			local keys = g.Data and (g.Data:get("Items") or {})[keyItem] or 0
			-- the daily free chest: the server lists our UserId in the chest's LockFreeUserIds attribute (Shared/ChestClaimants.mayClaim, the game's own check)
			-- and OpenChest then spends no key (WeeklyChallengeRewards.chestOpener prefers "free"). Without it the results screen says "Your Big Chest is waiting".
			-- UNVERIFIED live: the attribute value on a real free chest, so it is logged below.
			local freeAttr = c:GetAttribute("LockFreeUserIds")
			local free = type(freeAttr) == "string" and table.find(string.split(freeAttr, ","), tostring(LP.UserId)) ~= nil
			if free then
				log("INFO chest opened (big, free)", id, "free", freeAttr)
				g.N.OpenChest:FireServer(id)
			elseif Toggles.OpenBigChest.Value and keys > 0 then
				log("INFO chest opened (big)", id, keyItem, "keys", keys)
				g.N.OpenChest:FireServer(id)
			else
				log("INFO big chest left closed", "toggle", tostring(Toggles.OpenBigChest.Value), "keys", keys, "free", tostring(freeAttr))
			end
		end
	end
	return handled
end
local ab = Tabs.Raid:AddLeftGroupbox("Auto Raid", "castle")
QX.card(ab, "raid", { "AutoRaid" }, { "Raid" }, function() return ("Runs %d"):format(QX.stats.raids or 0) end)
ab:AddToggle("OpenBigChest", { Text = "Open big chest", Default = false, Tooltip = "Also opens the big chest at the end of a raid with a raid key. The daily free big chest is always opened." })
ab:AddToggle("AutoRaid", { Text = "Auto Raid", Default = false })
-- every raid the game has (RaidRun.getBaseIds), shown by name; the daily offer decides which of them are open today
local RAID_NAMES, RAID_ID = {}, {}
local okRaids, baseIds = pcall(function() return require(game:GetService("ReplicatedStorage").Config.RaidRun).getBaseIds() end)
for _, id in okRaids and baseIds or { "marines", "curse_city" } do
	local name = id:gsub("_", " "):gsub("(%a)(%w*)", function(a, b) return a:upper() .. b end)
	RAID_NAMES[#RAID_NAMES + 1] = name
	RAID_ID[name] = id
end
ab:AddDropdown("RaidChoice", { Text = "Raid", Icons = NATIVE and { ["Marines"] = QX.WI.pirate, ["Curse City"] = QX.WI.city } or nil, Values = table.move({ "All offered" }, 1, 1, #RAID_NAMES + 1, table.clone(RAID_NAMES)), Default = 1 })
-- the raids on offer today (RaidRun.offeredPairs(day), the call the offer screen makes); All offered alternates between them
-- wins left in this hour (RaidRun.allowanceLeft); 0 when unknown, which means "return"
function QX.raidLeft()
	local ok, v = pcall(function() return require(game:GetService("ReplicatedStorage").Config.RaidRun).allowanceLeft(bind().Data:get("RaidAllowance"), os.time()) end)
	return ok and v or 0
end
function QX.raidWant()
	if Options.RaidChoice.Value ~= "All offered" then return RAID_ID[Options.RaidChoice.Value] or "marines" end
	local RSv = game:GetService("ReplicatedStorage")
	local RR, RM = require(RSv.Config.RaidRun), require(RSv.Config.RaidMode)
	local day = RSv:GetAttribute(RM.DAY_ATTRIBUTE) or require(RSv.Config.Quests).dailyCurrentDay()
	local ids = {}
	for _, pr in RR.offeredPairs(day) do ids[#ids + 1] = pr.baseId end
	QX.raidRot = (QX.raidRot or 0) % #ids + 1
	return ids[QX.raidRot]
end
ab:AddDropdown("RaidAfter", { Text = "After each raid", Values = { "Retry", "Return" }, Default = 1 })
-- Tiers 1-10 are listed, locked ones marked. The game has no top tier (enemy level +5 per tier), but rewards stop growing at tier 5 and the full chest
-- starts at tier 7 (RaidRun.lastGrowthTier / FULL_CHEST_TIER), so 10 is plenty. A locked pick plays the highest open tier. "Highest" = newest open tier.
local AUTO_TIER = "Best I can clear"
ab:AddDropdown("RaidTier", { Text = "Tier", Values = { "Highest", AUTO_TIER, "1 (open)", "2 (locked)", "3 (locked)", "4 (locked)", "5 (locked)", "6 (locked)", "7 (locked)", "8 (locked)", "9 (locked)", "10 (locked)" }, Default = 3 })
-- "Best I can clear" state lives in a file because the hub reloads in every new place: "<tier to play next> <wins in a row> <tier of the run in progress>"
local autoFile = ROOT .. "/raid_auto_" .. LP.UserId .. ".txt"
local function autoLoad()
	local t, w, r = (isfile(autoFile) and readfile(autoFile) or ""):match("^(%d+) (%d+) (%d+)$")
	return tonumber(t) or 0, tonumber(w) or 0, tonumber(r) or 0
end
local function autoSave(t, w, r) pcall(writefile, autoFile, ("%d %d %d"):format(t, w, r)) end
local function raidTierNumber(opened)
	local v = Options.RaidTier.Value
	if v == AUTO_TIER then
		local t = autoLoad()
		return math.max(1, math.min(t > 0 and t or opened, opened))
	end
	local n = tonumber(v:match("^%d+"))
	if v == "Highest" or not n then return opened end
	if n > opened then log("INFO raid tier locked, playing", opened, "picked", n) return opened end
	return n
end
-- after a result: the tier to play next. Win on the newest open tier -> the tier it opens; 2 wins in a row on a lower tier -> one higher; defeat -> one lower.
local function autoAfterResult(won, opened, party)
	local t, w, r = autoLoad()
	if r < 1 then r = math.max(1, math.min(t > 0 and t or opened, opened)) end
	local nextTier
	if won then
		w += 1
		-- party: the room was played at the tier everyone has open, so a win there is a win on the newest open tier. The member's win has already opened the next one by now (opened = r + 1),
		-- which the solo rule would read as "a lower tier" and ask for a second win first (seen 2026-12-05: every tier took 2 wins).
		if r >= opened or w >= 2 or party then nextTier, w = r + 1, 0 else nextTier = r end
	else
		nextTier, w = math.max(1, r - 1), 0
	end
	autoSave(nextTier, w, r)
	return nextTier, r
end
task.spawn(function()
	local listed = 0
	while alive do
		local g = bind()
		if g.openedTier then
			local opened = g.openedTier()
			if opened ~= listed then
				listed = opened
				local values, keep = { "Highest", AUTO_TIER }, Options.RaidTier.Value
				for t = 1, math.max(10, opened + 1) do
					values[#values + 1] = t <= opened and (t .. " (open)") or (t .. " (locked)")
					if keep ~= "Highest" and keep ~= AUTO_TIER and tonumber(keep:match("^%d+")) == t then keep = values[#values] end -- the label changes when the tier opens
				end
				local want = pendingRestore.RaidTier -- the saved choice, applied now that its label exists ("2 (open)" only exists once tier 2 is open)
				if want then
					pendingRestore.RaidTier = nil
					local n = tonumber(tostring(want):match("^%d+"))
					for _, lbl in values do
						if lbl == want or (n and tonumber(lbl:match("^%d+")) == n) then keep = lbl break end
					end
				end
				Options.RaidTier:SetValues(values)
				Options.RaidTier:SetValue(keep)
				log("INFO raid tiers open", opened)
			end
		end
		-- right after a reload this must run fast: until it does, pendingRestore.RaidTier stays set and autosave holds off saving anything (seen 2026-11-30: bind()
		-- was not ready for a few seconds, which held up every setting's save, not just the tier, until the 2-minute fallback caught it)
		task.wait(pendingRestore.RaidTier and 1 or 10)
	end
end)

local raidsFile = ROOT .. "/raids_done_" .. LP.UserId .. ".txt"
local raidsDone = tonumber(isfile(raidsFile) and readfile(raidsFile)) or 0
ab:AddButton("Reset raid counter", function()
	raidsDone = 0
	pcall(writefile, raidsFile, "0")
	setBit("raid", "Raid: counter reset")
end)

local function pressText(text) -- press a visible button by its label, like a click
	for _, d in LP.PlayerGui:GetDescendants() do
		if d:IsA("TextLabel") and d.Text == text and d.Visible then
			local b = d
			while b and not b:IsA("GuiButton") do b = b.Parent end
			if b then
				for _, sig in { "Activated", "MouseButton1Click", "MouseButton1Down", "MouseButton1Up" } do pcall(firesignal, b[sig]) end
				return true
			end
		end
	end
	return false
end

-- Walk to the raid pad in Champion City (Auto Raid and Party Farm both start a room from there). Champion City streams out when we are in another world
-- (found 2026-11-30: RaidTrigger missing in Land of Ninjas), so warp first, then wait for it. Returns false when the pad was not found.
function QX.raidPad()
	local RS = game:GetService("ReplicatedStorage")
	local city = workspace.Maps:FindFirstChild("champion_city")
	local behaviour = city and city:FindFirstChild("Behaviour")
	local trig = behaviour and behaviour:FindFirstChild("RaidTrigger")
	local root = hrp()
	if not trig or (root and (trig.Position - root.Position).Magnitude > 80) then
		local wok, werr = xpcall(require(RS.Client.services.ClientHubWarpService).Warp, debug.traceback, "Raids", function() end)
		if not wok then log("ERROR raid warp", werr) end
		task.wait(8)
		city = workspace.Maps:WaitForChild("champion_city", 15)
		behaviour = city and city:WaitForChild("Behaviour", 15)
		trig = behaviour and behaviour:WaitForChild("RaidTrigger", 15)
		root = hrp()
	end
	if not trig or not root then log("ERROR raid pad not found after the warp") task.wait(10) return false end
	for _ = 1, 8 do -- script teleports over ~50 studs are refused, so finish the walk in hops
		local d = trig.Position - root.Position
		if d.Magnitude <= 6 then break end
		QX.hop(root, root.Position + d.Unit * math.min(35, d.Magnitude - 4))
		task.wait(0.4)
	end
	return true
end

local overSeen
local RV = { vote = nil, since = 0, lastAt = 0 } -- the end-of-raid vote the server has not acted on yet
local resultsWaitSince = nil -- when the current results screen started being awaited (see the ERROR log below)

-- ===== PARTY FARM =====
-- Raids together with another account (2026-12-05, owner: GilbertXII + Lobsterlegs55). One account hosts, the other is a member. They talk through a small state file each
-- writes, AnimeChampionsX/party/<UserId>.json, which the other reads, so both accounts must run on the same PC (one workspace folder). Facts (docs/features/party-farm.md):
-- a room is made with Lobby.SetChosenChallenge, the host invites with Lobby_InvitePlayer(userId) (same server only), the member joins with Lobby_RespondToInvite(roomId, true),
-- everyone readies with Lobby.SetReady(true, 1) and the server starts when all are ready. After a run all members vote together (MatchResults_SetVote); a member who leaves a
-- run alone is possible (MatchResults_LeaveRun), so the partner watch below makes the other one leave too. Rule (owner): a party member never goes back to the overworld alone.
do
local HS, TS, RSv = game:GetService("HttpService"), game:GetService("TeleportService"), game:GetService("ReplicatedStorage")
local dir = ROOT .. "/party"
if not isfolder(dir) then makefolder(dir) end
local P = { mine = {}, ids = {}, badAt = {}, cache = {}, list = {}, hopAt = 0, arrived = os.clock() } -- arrived: when this copy of the hub loaded = when this account entered the place
QX.P = P

local pv = Tabs.Party:AddLeftGroupbox("Party", "users") -- first, so the two accounts are the first thing in the tab
local pf = Tabs.Party:AddLeftGroupbox("Party Farm", "users")
QX.card(pf, "party", { "PartyFarm" }, { "Party" }, function() return ("Party runs %d"):format(QX.stats.partyRuns or 0) end)
pf:AddToggle("PartyFarm", { Text = "Party Farm", Default = false, Tooltip = "Raids together with the partner account. The host makes the room and starts it, the member joins. Neither goes back to the overworld alone. Both accounts need this on, on the same PC. With Auto Priority on, the host's job list decides what the party does and the members follow." })
pf:AddInput("PartyName", { Text = "Partner", Default = "", Placeholder = "Roblox username", Finished = true, Tooltip = "The other account's Roblox name. A party is up to 4 players: use the next two boxes for more. Every account lists all the others, all on the same PC." })
pf:AddInput("PartyName2", { Text = "Partner 2", Default = "", Placeholder = "optional", Finished = true })
pf:AddInput("PartyName3", { Text = "Partner 3", Default = "", Placeholder = "optional", Finished = true })
local roleIcons -- tiles with the game's own icons (native window only)
if NATIVE then pcall(function() local I = require(RSv.Config.ui.Icons) roleIcons = { Auto = I.Actions.Swap, Host = I.Raid.Key, Member = I.Inventory.Teams } end) end
pf:AddDropdown("PartyRole", { Text = "Role", Values = { "Auto", "Host", "Member" }, Default = 1, Icons = roleIcons, Tooltip = "Auto: the account with the lowest UserId of the party hosts. The raid and tier come from the host's Auto Raid settings." })
pf:AddLabel("The host's Auto Raid settings (Raid tab) pick the raid and tier. With Auto Priority on, the host's job list (Priority tab) picks the job, e.g. Smart Farm while the raid cap is spent, and the members follow.", true)

-- everyone side by side: avatar, name, role and where they are right now (2 per row, up to 4)
if pv.AddUIPassthrough then
	local GREEN, ORANGE, BLUE, GREY = Color3.fromRGB(80, 200, 120), Color3.fromRGB(240, 170, 60), Color3.fromRGB(90, 160, 240), Color3.fromRGB(130, 134, 150)
	local function mk(class, props, parent) local o = Instance.new(class) for k, v in props do o[k] = v end o.Parent = parent return o end
	local root = mk("Frame", { Name = "PartyCards", BackgroundTransparency = 1, Size = UDim2.new(1, 0, 1, 0) })
	local CARD_H = 184
	local function makeCard(i) -- 1 = me, 2..4 = the partners
		local col, row = (i - 1) % 2, (i - 1) // 2
		local f = mk("Frame", { Name = "Card" .. i, BackgroundColor3 = Color3.fromRGB(26, 28, 42), Size = UDim2.new(0.5, -6, 0, CARD_H), Position = UDim2.new(col * 0.5, col * 6, 0, row * (CARD_H + 8)), Visible = i <= 2 }, root)
		mk("UICorner", { CornerRadius = UDim.new(0, 12) }, f)
		mk("UIStroke", { Color = Color3.fromRGB(70, 74, 100), Thickness = 1 }, f)
		local img = mk("ImageLabel", { Name = "Avatar", BackgroundColor3 = Color3.fromRGB(40, 43, 62), Size = UDim2.fromOffset(84, 84), AnchorPoint = Vector2.new(0.5, 0), Position = UDim2.new(0.5, 0, 0, 12) }, f)
		mk("UICorner", { CornerRadius = UDim.new(1, 0) }, img)
		local dot = mk("Frame", { Name = "Dot", BackgroundColor3 = GREY, Size = UDim2.fromOffset(18, 18), AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 30, 0, 86), ZIndex = 3 }, f)
		mk("UICorner", { CornerRadius = UDim.new(1, 0) }, dot)
		mk("UIStroke", { Color = Color3.fromRGB(26, 28, 42), Thickness = 3 }, dot)
		local function line(y, h, size, bold) return mk("TextLabel", { BackgroundTransparency = 1, Font = bold and Enum.Font.GothamBold or Enum.Font.GothamMedium, TextSize = size, TextColor3 = Color3.new(1, 1, 1), TextTruncate = Enum.TextTruncate.AtEnd, Size = UDim2.new(1, -12, 0, h), Position = UDim2.new(0, 6, 0, y), Text = "" }, f) end
		return { frame = f, img = img, dot = dot, name = line(104, 24, 20, true), role = line(130, 20, 15, true), status = line(152, 22, 16, false) }
	end
	local cards = {}
	for i = 1, 4 do cards[i] = makeCard(i) end
	local pt = pv:AddUIPassthrough("PartyCards", { Instance = root, Height = CARD_H })
	local shown = 2
	local function layout(n) -- n cards on show; the box grows by one row for the 3rd and 4th
		for i, c in cards do c.frame.Visible = i <= n end
		if n ~= shown and pt and pt.Instance then
			shown = n
			pt.Instance.Size = UDim2.new(1, 0, 0, ((n + 1) // 2) * (CARD_H + 8) - 8)
		end
	end
	local thumbs = {}
	local function portrait(c, uid)
		if not uid or c.uid == uid then return end
		c.uid = uid
		task.spawn(function()
			if not thumbs[uid] then
				local ok, url = pcall(Players.GetUserThumbnailAsync, Players, uid, Enum.ThumbnailType.HeadShot, Enum.ThumbnailSize.Size150x150)
				thumbs[uid] = ok and url or ""
			end
			c.img.Image = thumbs[uid]
		end)
	end
	local function paint(c, uid, name, role, status, color)
		portrait(c, uid)
		c.name.Text, c.role.Text, c.status.Text = name, role, status
		c.role.TextColor3, c.status.TextColor3, c.dot.BackgroundColor3 = role == "HOST" and ORANGE or BLUE, color, color
	end
	local function where(place) return place == OVERWORLD_PLACE and "In the hub" or "In a run" end
	local function refresh()
		local names = P.names()
		local ok = P.setup()
		layout(1 + math.max(1, #names))
		paint(cards[1], LP.UserId, LP.DisplayName, ok and (P.isHost and "HOST" or "MEMBER") or "", where(game.PlaceId), GREEN)
		if #names == 0 then paint(cards[2], nil, "No partner", "", "Type the name on the left", GREY) return end
		for i, n in names do
			local c, uid = cards[i + 1], P.ids[n]
			if not uid then paint(c, nil, n, "", "Name not found", ORANGE)
			else
				local d = P.read(uid)
				local name, role = d and d.name or n, ok and (uid == P.hostUid and "HOST" or "MEMBER") or ""
				if not P.alive(d) then paint(c, uid, name, role, "Not farming", GREY)
				elseif P.here(uid) then paint(c, uid, name, role, "Here with you", GREEN)
				else paint(c, uid, name, role, d.place == OVERWORLD_PLACE and "Other server" or "In a run", d.place == OVERWORLD_PLACE and ORANGE or BLUE) end
			end
		end
	end
	task.spawn(function()
		task.wait(2) -- the P functions below are defined after this block
		while true do
			local ok, err = xpcall(refresh, debug.traceback)
			if not ok then log("ERROR party card", err) task.wait(30) end
			task.wait(2)
		end
	end)
end

-- Party Farm is a way to run Auto Raid: it switches Auto Raid on with it. With Auto Priority on, Priority flips Auto Raid itself (the raid is one job of the list), so Party Farm
-- then only means "the raid job is a party raid" and stays on when Priority switches Auto Raid off for another job.
local function prioOn() return Toggles.AutoPriority ~= nil and Toggles.AutoPriority.Value end
Toggles.PartyFarm:OnChanged(function()
	if Toggles.PartyFarm.Value then
		if not prioOn() and not Toggles.AutoRaid.Value then Toggles.AutoRaid:SetValue(true) end
	elseif not prioOn() and Toggles.AutoRaid.Value then
		QX.off("AutoRaid")
	end
	P.write()
end)
Toggles.AutoRaid:OnChanged(function() if not Toggles.AutoRaid.Value and Toggles.PartyFarm.Value and not prioOn() then QX.off("PartyFarm") end end)

local function pfile(uid) return dir .. "/" .. uid .. ".json" end
function P.write()
	P.setup() -- host/member must be known before the partner reads it
	local m = P.mine
	m.t, m.uid, m.name, m.place, m.job, m.on, m.host = os.time(), LP.UserId, LP.Name, game.PlaceId, game.JobId, Toggles.PartyFarm.Value, P.isHost == true
	m.pjob = P.isHost and prioOn() and QX.partyPick or nil -- the job the host's Priority picked; the members run the same one
	local ok, err = pcall(writefile, pfile(LP.UserId), HS:JSONEncode(m))
	if not ok then log("ERROR party state write", tostring(err)) end
end
function P.read(uid) -- a partner's file; the last good copy when a read fails (a half-written file fails once)
	if not uid then return nil end
	local ok, d = pcall(function() return HS:JSONDecode(readfile(pfile(uid))) end)
	if ok and type(d) == "table" then P.cache[uid] = d end
	return P.cache[uid]
end
function P.alive(d) return d ~= nil and d.on == true and math.abs(os.time() - (d.t or 0)) < 30 end
function P.here(uid) return uid ~= nil and Players:GetPlayerByUserId(uid) ~= nil end
function P.isPartner(uid) for _, p in P.list do if p.uid == uid then return true end end return false end
function P.names() -- the typed partner names, lowercase, no blanks or repeats (a party is 4 players: up to 3 partners)
	local out, seen = {}, {}
	for _, k in { "PartyName", "PartyName2", "PartyName3" } do
		local o = Options[k]
		local n = o and (tostring(o.Value or ""):gsub("%s", "")):lower() or ""
		if n ~= "" and not seen[n] then seen[n] = true out[#out + 1] = n end
	end
	return out
end
-- the partners' UserIds (from their state files, else Roblox) and which of us hosts. Every account lists all the others, so Auto (the lowest UserId hosts) picks the same host everywhere.
function P.setup()
	local names = P.names()
	if #names == 0 then P.list = {} return false, "set the partner name" end
	local list, bad = {}, nil
	for _, n in names do
		local uid = P.ids[n]
		if not uid and os.clock() >= (P.badAt[n] or 0) then
			local okl, files = pcall(listfiles, dir)
			for _, f in okl and files or {} do
				local okr, d = pcall(function() return HS:JSONDecode(readfile(f)) end)
				if okr and type(d) == "table" and tostring(d.name):lower() == n and d.uid ~= LP.UserId then uid = d.uid break end
			end
			if not uid then
				local oki, id = pcall(Players.GetUserIdFromNameAsync, Players, n)
				if oki then uid = id end
			end
			if uid then P.ids[n] = uid else P.badAt[n] = os.clock() + 30 end
		end
		if not uid then bad = bad or ("partner '%s' not found"):format(n)
		elseif uid == LP.UserId then bad = bad or "a partner is this account"
		else list[#list + 1] = { uid = uid, name = n } end
	end
	P.list = list
	if bad then return false, bad end
	local lowest = true
	for _, p in list do if p.uid < LP.UserId then lowest = false end end
	local r = Options.PartyRole.Value
	P.isHost = r == "Host" or (r == "Auto" and lowest)
	if P.isHost then P.hostUid = LP.UserId
	else
		local host, low
		for _, p in list do
			if not low or p.uid < low then low = p.uid end
			local d = r == "Member" and P.read(p.uid) -- Member: the host is whoever says so; Auto: the lowest UserId
			if d and d.host and P.alive(d) then host = host or p.uid end
		end
		P.hostUid = host or low
	end
	return true
end
function QX.partyHost() return P.setup() and P.isHost == true end
function P.watchList() -- who must be around: the host needs everyone, a member needs the host
	if P.isHost then return P.list end
	for _, p in P.list do if p.uid == P.hostUid then return { p } end end
	return {}
end
function P.sameServer()
	local w = P.watchList()
	if #w == 0 then return false end
	for _, p in w do if not P.here(p.uid) then return false end end
	return true
end
function QX.partyCapWait() -- seconds until everyone has a raid win left in the hour (the longest wait of the party)
	P.setup()
	local w = P.mine.capWait or 0
	for _, p in P.list do
		local d = P.read(p.uid)
		if P.alive(d) then w = math.max(w, d.capWait or 0) end
	end
	return w
end
function QX.partyFollow() -- a member under Auto Priority: true + the host's job (nil = no word yet); false when we host, or Party Farm / Priority is off
	if not (Toggles.PartyFarm.Value and prioOn()) or not P.setup() or P.isHost then return false end
	local d = P.read(P.hostUid)
	return true, P.alive(d) and d.pjob or nil
end
function QX.partyOpened(opened) -- the tier is chosen for everyone: the lowest one open
	for _, p in P.list do
		local d = P.read(p.uid)
		if d and type(d.opened) == "number" then opened = math.min(opened, d.opened) end
	end
	return opened
end
function P.snap(g) -- the numbers the partner needs from us
	local m = P.mine
	m.opened = g.openedTier and g.openedTier() or 1
	m.left = QX.raidLeft()
	local okc, w = pcall(function() return require(RSv.Config.RaidRun).allowanceWait(g.Data:get("RaidAllowance"), os.time()) end)
	m.capWait = okc and w or 0
end
task.spawn(function()
	waitReady()
	while alive do
		if Toggles.PartyFarm.Value then
			local ok, err = xpcall(function() P.setup() P.snap(bind()) P.write() end, debug.traceback)
			if not ok then log("ERROR party state", err) end
		end
		task.wait(3)
	end
end)

-- invites: only the partner's (the host) is accepted; anyone else's is left to the game's own prompt
do
	local okN, N = pcall(require, RSv.Network)
	if okN then
		local c1 = N.Lobby_InviteReceived.OnClientEvent:Connect(function(_, lobbyId, info)
			if not alive or not Toggles.PartyFarm.Value or type(info) ~= "table" or not P.setup() or P.isHost then return end
			if info.inviterUserId == P.hostUid then
				log("INFO party invite from the host, joining", tostring(lobbyId), tostring(info.baseId), "tier", tostring(info.tier))
				N.Lobby_RespondToInvite:FireServer(lobbyId, true)
			end
		end)
		local c2 = N.Lobby_InviteResponse.OnClientEvent:Connect(function(uid, reply)
			if alive and P.isPartner(uid) then log("INFO party invite answer", tostring(reply)) end
		end)
		local c3 = TS.TeleportInitFailed:Connect(function(plr, res, msg)
			if plr == LP then
				P.mine.hopFails = (P.mine.hopFails or 0) + 1
				log("ERROR party hop refused", tostring(res), tostring(msg), "fails", P.mine.hopFails)
			end
		end)
		Library:OnUnload(function() c1:Disconnect() c2:Disconnect() c3:Disconnect() end)
	end
end

local function blockText(why) -- a refusal is a table { template = "No {classes}", args = { classes = { text = "Vanguards" } } } (read live 2026-12-04), "" or nil when allowed
	if type(why) == "table" then
		local cls = why.args and why.args.classes
		return ((why.template or "Not allowed"):gsub("{classes}", type(cls) == "table" and tostring(cls.text) or tostring(cls)))
	end
	return type(why) == "string" and why ~= "" and why or nil
end
local function blockOf(room, uid)
	local i = table.find(room.memberUserIds or {}, uid)
	return i and blockText(room.memberBlockReasons and room.memberBlockReasons[i])
end
local function who(pst) return (pst and pst.name) or tostring(Options.PartyName.Value) end
local function leave(Lobby, why, backoff)
	log("INFO party: leaving the room", why)
	pcall(Lobby.Leave)
	P.backoff = os.clock() + (backoff or 5)
	P.roomId = nil
	task.wait(1.5)
end

-- A free public server that both accounts can enter (2+ free slots), from the games API; nil when the list cannot be read.
function P.freeServer()
	local ok, res = pcall(function() return HS:JSONDecode(game:HttpGet("https://games.roblox.com/v1/games/" .. OVERWORLD_PLACE .. "/servers/Public?limit=50&sortOrder=Asc")) end)
	local best
	for _, s in ok and type(res) == "table" and res.data or {} do
		local free = (s.maxPlayers or 0) - (s.playing or 0)
		if s.id ~= game.JobId and free >= 3 and (not best or free > best.free) then best = { id = s.id, free = free } end
	end
	return best and best.id
end

-- Not in the same server: the member goes to the host's server (TeleportToPlaceInstance with the host's JobId, from its state file). If that fails 3 times the member
-- asks the host to come instead (swap). If that fails too the host picks a free public server (meet) and both go there. After 5 minutes it starts over.
function P.hop(pst)
	local m = P.mine
	if (m.swap or m.meet) and os.time() - (m.swapAt or 0) > 300 then m.swap, m.meet, m.hopFails = nil, nil, 0 end
	if not P.isHost and not m.swap and (m.hopFails or 0) >= 3 then m.swap, m.swapAt, m.hopFails = true, os.time(), 0 log("INFO party: cannot reach the host's server, asking the host to come") end
	if P.isHost and pst.swap and not m.meet and (m.hopFails or 0) >= 3 then
		local id = P.freeServer()
		log("INFO party: cannot reach the partner's server either, meeting in", tostring(id))
		if id then m.meet, m.swapAt, m.hopFails = id, os.time(), 0 else m.hopFails = 0 end
	end
	local target = (pst.meet and { job = pst.meet }) or (m.meet and { job = m.meet }) or (not P.isHost and not m.swap and pst) or (P.isHost and pst.swap and pst) or nil
	if not target then setBit("raid", ("Party: waiting for %s to join this server"):format(who(pst))) return end
	if os.clock() < P.hopAt then setBit("raid", ("Party: joining %s's server"):format(who(pst))) return end
	P.hopAt = os.clock() + 25
	log("INFO party hop to", who(pst), "job", tostring(target.job))
	setBit("raid", ("Party: joining %s's server"):format(who(pst)))
	P.write()
	local ok, err = pcall(TS.TeleportToPlaceInstance, TS, OVERWORLD_PLACE, target.job, LP)
	if not ok then m.hopFails = (m.hopFails or 0) + 1 log("ERROR party hop", tostring(err)) end
end

local function joinNames(ps) local t = {} for _, p in ps do local d = P.cache[p.uid] t[#t + 1] = d and d.name or p.name end return table.concat(t, ", ") end

function P.hostStep(g, Lobby, room)
	local Fusion = require(RSv.Packages.Fusion)
	local list = P.list
	local capWait = P.mine.capWait or 0 -- 15 wins per hour each; everyone must have room
	local opened = g.openedTier and g.openedTier() or 1 -- a tier everyone has open
	for _, p in list do
		local d = P.read(p.uid)
		capWait = math.max(capWait, d and d.capWait or 0)
		opened = math.min(opened, d and type(d.opened) == "number" and d.opened or 1)
	end
	if capWait > 0 then
		setBit("raid", ("Party: 15 wins/hour cap reached, next one in %d:%02d"):format(capWait // 60, capWait % 60))
		task.wait(math.min(capWait, 20))
		return
	end
	if room == nil then
		P.roomId = nil
		if os.clock() < (P.backoff or 0) then setBit("raid", "Party: waiting a moment before the next room") return end
		raidBusy = true
		setBit("raid", "Party: making the room")
		if not QX.raidPad() then return end
		local startTier = raidTierNumber(opened)
		if Options.RaidTier.Value == AUTO_TIER then local _, w = autoLoad() autoSave(startTier, w, startTier) end
		local want = QX.raidWant()
		QX.applyTeam("raid:" .. want) -- our team for this raid goes on before the room exists, like the solo start
		Lobby.SetChosenChallenge(want, startTier)
		task.wait(1.5)
		if Fusion.peek(Lobby.CurrentLobby) == nil then
			log("ERROR party room was not made", want, "tier", startTier) -- the server's reason is in the game's alert (not on offer, tier locked, ...)
			P.backoff = os.clock() + 20
			return
		end
		log("INFO party room made", want, "tier", startTier)
		return
	end
	if P.roomId ~= room.id then P.roomId, P.invites, P.inviteAt, P.seen, P.readySince, P.waitSince, P.banTried = room.id, 0, 0, {}, nil, nil, false end
	if room.leaderUserId ~= LP.UserId then leave(Lobby, "not our room") return end
	local missing = {}
	for _, p in list do
		if table.find(room.memberUserIds, p.uid) then P.seen[p.uid] = true
		else
			if P.seen[p.uid] then leave(Lobby, joinNames({ p }) .. " left the room") return end -- one leaves, the others leave too; a fresh room is made next
			missing[#missing + 1] = p
		end
	end
	if #missing > 0 then
		if room.state ~= "selecting" then return end
		if os.clock() - P.inviteAt > 8 then
			if P.invites >= 12 then log("ERROR party:", joinNames(missing), "did not join after 12 invites") leave(Lobby, "no answer to the invites", 30) return end
			P.inviteAt, P.invites = os.clock(), P.invites + 1
			log("INFO party invite", joinNames(missing), "#", P.invites)
			for _, p in missing do g.N.Lobby_InvitePlayer:FireServer(p.uid) end
		end
		setBit("raid", ("Party: waiting for %s to join (invite %d)"):format(joinNames(missing), P.invites))
		return
	end
	local mine = blockOf(room, LP.UserId)
	if mine then
		if not P.banTried then P.banTried = true QX.applyTeam("raid_ban") task.wait(2.5) return end
		log("ERROR party host blocked:", mine)
		leave(Lobby, "we are blocked: " .. mine, 60)
		return
	end
	local theirs, blocked
	for _, p in list do
		local b = blockOf(room, p.uid)
		if b then theirs, blocked = b, p break end
	end
	if theirs then
		P.pBlockSince = P.pBlockSince or os.clock()
		setBit("raid", ("Party: %s cannot play this yet (%s)"):format(joinNames({ blocked }), theirs))
		if os.clock() - P.pBlockSince > 45 then log("ERROR party:", joinNames({ blocked }), "is blocked:", theirs) P.pBlockSince = nil leave(Lobby, "partner blocked", 60) end
		return
	end
	P.pBlockSince = nil
	if table.find(room.readyUserIds or {}, LP.UserId) then -- the server counts down and teleports; if it does not within 60 s, start over
		P.readySince = P.readySince or os.clock()
		setBit("raid", "Party: starting")
		if os.clock() - P.readySince > 60 then P.readySince = nil leave(Lobby, "ready for 60 s without a teleport") end
		return
	end
	P.readySince = nil
	local notReady = {}
	for _, p in list do
		if not table.find(room.readyUserIds or {}, p.uid) then notReady[#notReady + 1] = p end
	end
	if #notReady > 0 then -- the host readies last
		P.waitSince = P.waitSince or os.clock()
		setBit("raid", ("Party: waiting for %s to ready up"):format(joinNames(notReady)))
		if os.clock() - P.waitSince > 120 then P.waitSince = nil log("ERROR party:", joinNames(notReady), "did not ready up in 2 min") leave(Lobby, "partner not ready", 20) end
		return
	end
	P.waitSince = nil
	log("INFO party: everyone is in and ready, starting")
	Lobby.SetReady(true, 1)
	for _ = 1, 10 do -- the first press is sometimes not taken (see the solo start)
		task.wait(2)
		local cur = Fusion.peek(Lobby.CurrentLobby)
		if cur == nil or table.find(cur.readyUserIds or {}, LP.UserId) then break end
		Lobby.SetReady(true, 1)
	end
end

function P.memberStep(g, Lobby, room, pst)
	local name = who(pst)
	if room == nil then P.roomId = nil setBit("raid", ("Party: waiting for %s's invite"):format(name)) return end
	if P.roomId ~= room.id then P.roomId, P.teamFor, P.readyAt, P.banTried = room.id, nil, 0, false end
	if room.leaderUserId ~= P.hostUid or not table.find(room.memberUserIds, P.hostUid) then leave(Lobby, "not the host's room") return end
	local base = room.gamemodeData and room.gamemodeData.baseId
	if base and P.teamFor ~= room.id then
		P.teamFor = room.id
		QX.applyTeam("raid:" .. base) -- the team set for this raid, like the host did
	end
	local mine = blockOf(room, LP.UserId)
	if mine then
		if not P.banTried then P.banTried = true QX.applyTeam("raid_ban") task.wait(2.5) return end
		log("ERROR party member blocked:", mine)
		setBit("raid", ("Party: cannot play this raid (%s)"):format(mine))
		return -- the host leaves the room after 45 s
	end
	P.banTried = false
	if room.state == "selecting" and not table.find(room.readyUserIds or {}, LP.UserId) and os.clock() - P.readyAt > 2 then
		P.readyAt = os.clock()
		log("INFO party: ready")
		Lobby.SetReady(true, 1)
	end
	setBit("raid", "Party: ready, waiting for the host")
end

-- one step of the overworld side (called by the raid loop instead of the solo start)
function QX.partyStep(g, Lobby, room)
	local ok, why = P.setup()
	if not ok then setBit("raid", "Party: " .. why) return end
	P.snap(g)
	P.write()
	local gone = {}
	for _, p in P.watchList() do
		if not P.alive(P.read(p.uid)) then gone[#gone + 1] = p end
	end
	if #gone > 0 then setBit("raid", ("Party: waiting for %s (Party Farm on, same PC)"):format(joinNames(gone))) return end
	local hosts = P.isHost and 1 or 0
	for _, p in P.list do
		local d = P.read(p.uid)
		if P.alive(d) and d.host then hosts += 1 end
	end
	if hosts ~= 1 then -- exactly one host; the partners' files may be stale for a few seconds after a reload
		setBit("raid", ("Party: %d accounts are set to host, there must be exactly one"):format(hosts))
		P.clashAt = P.clashAt or os.clock()
		if os.clock() - P.clashAt > 20 and os.clock() - (P.clashLog or 0) > 60 then
			P.clashLog = os.clock()
			log("ERROR party:", hosts, "accounts act as host - change a Role")
		end
		return
	end
	P.clashAt = nil
	local pst = P.read(P.hostUid) -- a member follows the host's file
	if not P.sameServer() then
		-- never alone: a room without the partners is dropped, then the servers are joined up
		if room ~= nil then leave(Lobby, "a partner is not in this server") return end
		local tgt, away = pst, {}
		if P.isHost then
			tgt = nil
			for _, p in P.list do
				local d = P.read(p.uid)
				if not P.here(p.uid) then
					away[#away + 1] = p
					if d.place == OVERWORLD_PLACE and (not tgt or d.swap) then tgt = d end
				end
			end
		else away = { { uid = P.hostUid, name = who(pst) } } end
		if tgt and tgt.place == OVERWORLD_PLACE then P.hop(tgt) else setBit("raid", ("Party: waiting for %s (in a run or loading)"):format(joinNames(away))) end
		return
	end
	P.mine.hopFails, P.mine.swap, P.mine.meet = 0, nil, nil
	if P.isHost then P.hostStep(g, Lobby, room) else P.memberStep(g, Lobby, room, pst) end
end

-- inside a run: when a partner is gone (and the run is still going) we leave too. Grace: the partner may load a minute after us.
function QX.partyRunWatch(g, ended)
	if not P.setup() then return false end
	if P.sameServer() then P.goneAt = nil return false end
	if ended or os.clock() - P.arrived < 90 then return false end -- a finished run is handled by the vote, which returns when the partner is gone
	P.goneAt = P.goneAt or os.clock()
	if os.clock() - P.goneAt < 10 then return false end
	if os.clock() - (P.leaveAt or 0) > 3 then
		P.leaveAt = os.clock()
		log("INFO party: a partner left the run, leaving too")
		setBit("raid", "Party: partner left, leaving the run")
		g.N.MatchResults_LeaveRun:FireServer(1) -- what the game's Forfeit button sends (ticket 1 like the votes)
	end
	return true
end

-- after a run: the host decides retry/lobby (the solo rule plus: everyone has wins left, everyone is still here), the members vote the same. nil = no vote yet.
function QX.partyDecide(solo)
	if not P.setup() then return "lobby" end
	if not P.isHost then return nil end
	local d = solo
	local left = QX.raidLeft()
	for _, p in P.list do
		local pst = P.read(p.uid)
		left = math.min(left, pst and type(pst.left) == "number" and pst.left or 0)
	end
	if d == "retry" and (not P.sameServer() or left <= 0) then d = "lobby" end
	P.mine.vote, P.mine.voteAt = d, os.time()
	P.write()
	log("INFO party decision", d)
	return d
end
function QX.partyVoteNow(RV)
	if not P.setup() then return nil end
	if P.isHost then
		if RV.vote == "retry" and not P.sameServer() then return QX.partyDecide("lobby") end -- a partner left after the vote: a retry would start short
		return nil
	end
	local pst = P.read(P.hostUid)
	if pst and pst.vote and (pst.voteAt or 0) >= (RV.at or 0) - 15 then return pst.vote end -- only a decision made for this result
	if not P.sameServer() then return "lobby" end
	return nil
end
end
task.spawn(function()
	waitReady()
	while alive do
		if Toggles.AutoRaid.Value then
			local ok, err = xpcall(function()
				local RS = game:GetService("ReplicatedStorage")
				local g = bind()
				if not g.N then return end
				if game.PlaceId == RAID_PLACE then
					FS.need()
					if Toggles.PartyFarm.Value and QX.partyRunWatch(g, resultsOver or lastOutcome ~= nil) then return end -- the partner left the run: so do we
					local over = resultsOver -- the server's verdict; the on-screen Return button is only a fallback
					-- FIXED 2026-12-03: the fallback used to fire on any visible "Return" label, also in the middle of a raid (live: 20:54:58, 96 s in, no verdict). That marked the
					-- raid handled (overSeen), so the REAL victory 2 minutes later was skipped: no chest, no key spent, and the game teleported us out 12 s later. The server's own
					-- snapshot arrives ~4 s after the banner every time, so the label counts only after a victory/defeat banner has been up for 10 s without a snapshot.
					if not over and (lastOutcome == "victory" or lastOutcome == "defeat") and QX.outcomeAt and os.clock() - QX.outcomeAt > 10 then
						for _, d in LP.PlayerGui:GetDescendants() do
							if d:IsA("TextLabel") and d.Text == "Return" and d.Visible then over = true break end
						end
					end
					if not over and lastOutcome then
						-- the fight is over but the results screen (VICTORY/DEFEAT, Return/Retry/Next, stats) has not finished its own open animation yet. CORRECTION
						-- 2026-11-30: there is no on-screen button labelled "Results" to speed this up - a full UI dump at 0/1.5/3/5/8 s after 5 live wins (both Retry and
						-- Return modes) never found that text anywhere; a "pressText(Results)" call here was dead code and has been removed. The screen reliably
						-- finishes opening within 5-8 s on its own for a normal stage. CAUGHT LIVE 2026-11-30: the outcome banner also fires at the transition INTO a
						-- raid's boss stage (own 5 min timer), not just at the raid's true end - that is not a stall, Auto Farm keeps fighting the boss in its own
						-- loop regardless of this wait. So the "something is really wrong" threshold has to clear a full boss fight, not just the usual animation.
						resultsWaitSince = resultsWaitSince or os.clock()
						local waited = os.clock() - resultsWaitSince
						if waited > 420 and math.floor(waited) % 60 == 0 then -- past a boss stage's own timer (5 min) + a buffer: now it is a real problem
							log("ERROR raid results screen did not open", string.format("%.0f", waited), "s after", tostring(lastOutcome))
						end
						return
					end
					resultsWaitSince = nil
					if not over then overSeen = false RV.vote = nil return end
					if overSeen then -- this results screen was already handled (a retry reuses the same server)
						-- party: the member votes what the host decided (a fresh decision only), the host re-decides if the partner is gone
						if Toggles.PartyFarm.Value then
							local pv = QX.partyVoteNow(RV)
							if pv and pv ~= RV.vote then RV.vote, RV.since, RV.lastAt = pv, os.clock(), 0 end
						end
						-- the vote can be refused: Retry/Next stay locked ~30 s after a win (owner screenshot 2026-11-30, "Retry 0:26"; the hub sat 5 min after one early
						-- vote). Send it again every 2 s; if Retry is still refused after 45 s, fall back to Return.
						if RV.vote and os.clock() - RV.lastAt > 2 then
							if RV.vote == "retry" and os.clock() - RV.since > 45 and (not Toggles.PartyFarm.Value or QX.partyHost()) then
								RV.vote = "lobby"
								if Toggles.PartyFarm.Value then QX.partyDecide("lobby") end
								log("ERROR raid retry still refused after 45 s, returning instead")
							end
							RV.lastAt = os.clock()
							if RV.logged ~= RV.vote then RV.logged = RV.vote log("INFO vote sent", RV.vote) end g.N.MatchResults_SetVote:FireServer(RV.vote, 1)
						end
						return
					end
					overSeen = true
					RV.logged = nil RV.at = os.time() -- party members only follow a host decision made after this moment
					-- raid over (won or lost) -> chest, count, leave. The run chest does not exist yet when the verdict arrives (live 2026-11-30: 0 chests at the banner,
					-- spawned ~4 s later, and a vote sent before it skipped it), so claim the moment it appears, then leave at once.
					local chestDeadline = os.clock() + 12
					local lastNew = nil
					repeat
						if claimChests(g) > 0 then lastNew = os.clock() end
						task.wait(0.1)
					until os.clock() > chestDeadline or (lastNew and os.clock() - lastNew > 2.5) -- the small and the big chest spawn a moment apart: keep looking after the first
					if not lastNew and lastOutcome ~= "defeat" then log("ERROR raid: no chest appeared within 12 s of the verdict") end
					raidsDone += 1
					local stageText = ""
					for _, d in LP.PlayerGui:GetDescendants() do if d:IsA("TextLabel") and d.Name == "StageLabel" then stageText = d.Text:gsub("^Raid %- ", "") end end
					local opened = g.openedTier and g.openedTier() or 1
					if Toggles.PartyFarm.Value then opened = QX.partyOpened(opened) end -- the tier is chosen for both accounts
					local autoMode = Options.RaidTier.Value == AUTO_TIER and (not Toggles.PartyFarm.Value or QX.partyHost()) -- the member's own tier progress is not touched by party runs
					local playedTier = autoMode and select(3, autoLoad()) or raidTierNumber(opened)
					if autoMode and playedTier < 1 then playedTier = raidTierNumber(opened) end
					reportRun("Raid", (Options.RaidChoice.Value or "Raid") .. " (Tier " .. playedTier .. ")", stageText, lastOutcome == "victory" and true or (lastOutcome == "defeat" and false or nil))
					local nextTier = playedTier
					if autoMode and lastOutcome then
						nextTier = autoAfterResult(lastOutcome == "victory", opened, Toggles.PartyFarm.Value)
						log("INFO raid auto tier: played", playedTier, lastOutcome, "-> next", nextTier)
					end
					lastOutcome = nil
					pcall(writefile, raidsFile, tostring(raidsDone))
					setBit("raid", ("Raid: finished %d"):format(raidsDone))
					-- no waiting: the chest request and the vote go out back to back (owner 2026-11-30: do not wait for the results screen)
					RV.vote = (Options.RaidAfter.Value == "Retry" and nextTier == playedTier and (not Toggles.AutoPriority.Value or QX.raidLeft() > 0)) and "retry" or "lobby" -- under Auto Priority: retry while the hourly cap has room, then return so the job list is looked at again
					if Toggles.PartyFarm.Value then RV.vote = QX.partyDecide(RV.vote) end -- host: also needs the partner's cap and presence, then tells the member; member: nil until the host has decided
					RV.since, RV.lastAt = os.clock(), os.clock()
					if RV.vote then if RV.logged ~= RV.vote then RV.logged = RV.vote log("INFO vote sent", RV.vote) end g.N.MatchResults_SetVote:FireServer(RV.vote, 1) end -- retry: what the results screen's Retry sends (recorded); lobby: what Return sends
					log("INFO raid over handled", "chest + vote sent")
					if Toggles.PartyFarm.Value then log("INFO party run done", tostring(RV.vote)) end
					task.wait(1) -- overSeen keeps this results screen from being handled twice
				elseif game.PlaceId == OVERWORLD_PLACE then
					local Lobby = require(RS.Client.services.ClientLobbyService)
					local room = require(RS.Packages.Fusion).peek(Lobby.CurrentLobby)
					if Toggles.PartyFarm.Value then QX.partyStep(g, Lobby, room) return end -- the party starter replaces the solo one below
					-- a room we are ready in is about to teleport; an unready one (seen 2026-11-30: curse_city tier 3, state "selecting", stuck 10 min) needs the start sent again
					if room ~= nil and table.find(room.readyUserIds or {}, LP.UserId) then
						-- ready, so the teleport should come within ~20 s; if it does not (seen on GilbertXII 2026-12-02: the lobby sat open for minutes) leave the room and start again
						QX.readySince = QX.readySince or os.clock()
						if os.clock() - QX.readySince > 60 then
							log("INFO raid room has been ready for 60 s without a teleport, leaving it and starting again", tostring(room.state))
							QX.readySince = nil
							pcall(Lobby.Leave)
							task.wait(3)
						end
						return
					end
					QX.readySince = nil
					-- Update 1: 15 raid wins per hour (RaidRun.allowance*, data RaidAllowance {period, used}); past the cap the server refuses every start, so wait for the refill.
					local capWait = require(RS.Config.RaidRun).allowanceWait(g.Data:get("RaidAllowance"), os.time())
					if capWait > 0 then
						setBit("raid", ("Raid: 15 wins/hour cap reached, next one in %d:%02d"):format(capWait // 60, capWait % 60))
						QX.capLogged = QX.capLogged or log("INFO raid hourly cap reached, waiting", capWait) or true
						task.wait(math.min(capWait, 30))
						return
					end
					QX.capLogged = nil
					if room ~= nil then log("INFO raid room is not ready, starting it", tostring(room.state)) end
					raidBusy = true
					setBit("raid", "Raid: starting")
					if not QX.raidPad() then return end
					local startTier = raidTierNumber(g.openedTier and g.openedTier() or 1)
					if Options.RaidTier.Value == AUTO_TIER then local _, w = autoLoad() autoSave(startTier, w, startTier) end -- remember which tier this run is
					-- A raid's daily wildcard can ban a class (Curse City "No Vanguards"); the server then refuses the ready press for ever (owner, 2026-12-04: hours stuck).
					-- The room lists our refusal in memberBlockReasons (PartyRules.memberBlockReason). Auto Teams: the team set for this raid goes on first, and if the raid still bans
					-- one of its classes, the "a class is banned" team is tried. Still refused: leave and wait (never another raid, owner 2026-12-04).
					local function blockedHere()
						local cur = require(RS.Packages.Fusion).peek(Lobby.CurrentLobby)
						local i = cur and table.find(cur.memberUserIds or {}, LP.UserId)
						local why = i and cur.memberBlockReasons and cur.memberBlockReasons[i]
						-- the reason is a table { template = "No {classes}", args = { classes = { text = "Vanguards" } } } (read live 2026-12-04), "" or nil when allowed
						if type(why) == "table" then
							local cls = why.args and why.args.classes
							return ((why.template or "Not allowed"):gsub("{classes}", type(cls) == "table" and tostring(cls.text) or tostring(cls)))
						end
						return type(why) == "string" and why ~= "" and why or nil
					end
					local want = QX.raidWant()
					QX.applyTeam("raid:" .. want)
					Lobby.SetChosenChallenge(want, startTier)
					task.wait(1.5)
					local blocked = blockedHere()
					if blocked then
						log("ERROR raid blocked for our team", want, "tier", startTier, tostring(blocked))
						if QX.applyTeam("raid_ban") then task.wait(2.5) blocked = blockedHere() end
					end
					if blocked then
						pcall(Lobby.Leave)
						setBit("raid", "Raid: team not allowed (" .. blocked .. ")")
						task.wait(60) -- the daily rotation changes every 2 days at 08:00 UTC; do not hammer the server meanwhile
						return
					end
					task.wait(1.5)
					Lobby.SetReady(true, 1) -- the second argument is the teleport-transition ticket (the recorded call sends 1)
					-- 2026-12-04: the first ready press is sometimes not taken (log 21:28:16: room still "selecting" after the fixed 20 s wait, ~35 s lost), so check every 2 s and press again
					for _ = 1, 10 do
						task.wait(2)
						local cur = require(RS.Packages.Fusion).peek(Lobby.CurrentLobby)
						if cur == nil or table.find(cur.readyUserIds or {}, LP.UserId) then break end
						log("INFO raid ready press not taken, pressing again", tostring(cur.state))
						Lobby.SetReady(true, 1)
					end
				end
			end, debug.traceback)
			raidBusy = false
			if not ok then log("ERROR raid", err) task.wait(3) end
		end
		task.wait(game.PlaceId == RAID_PLACE and 0.25 or (Toggles.PartyFarm.Value and 2 or 5)) -- inside a raid: notice the verdict at once; a party waits for its partner, so it looks more often
	end
end)

-- ===== POPUPS (always on, built in) =====
-- Closes "Click to continue" / "Tap to continue" screens (rewards, unlock and evolve reveals, dialogue). The game closes them on the Activated event of a
-- button, so the same event is fired. Found in the dump 2026-11-30 (ContinuePrompt is only the label; ResourcesGet/UnlockReveal/EvolveReveal own the button).
local function isShown(o)
	while o and o ~= LP.PlayerGui do
		if o:IsA("GuiObject") and not o.Visible then return false end
		if o:IsA("ScreenGui") and not o.Enabled then return false end
		o = o.Parent
	end
	return o == LP.PlayerGui
end
local function pressButton(b)
	for _, sig in { "Activated", "MouseButton1Click", "MouseButton1Down", "MouseButton1Up" } do
		local ok, err = pcall(firesignal, b[sig])
		if not ok then log("ERROR popup firesignal", sig, err) end
	end
end
local function dismissPopups()
	local view = workspace.CurrentCamera.ViewportSize
	for _, l in LP.PlayerGui:GetDescendants() do
		-- "Pin <quest>? You can pin up to 3 quests" appears after a quest is accepted while 3 are pinned. Pins only choose what the on-screen tracker shows (quest
		-- progress does not depend on them), so answer "Don't pin" and keep the player's own pins (owner, 2026-11-30).
		-- The Updates window (patch notes) opens by itself after each update and covers the screen (seen 2026-12-04). CloseWindow is the game's own close; no window = no-op.
		if l:IsA("TextLabel") and l.Text == "Updates" and l.AbsoluteSize.X > 150 and isShown(l) then
			log("INFO updates window closed")
			pcall(require(RS.Client.services.ClientUIService).CloseWindow, "Updates")
			task.wait(0.5)
		elseif l:IsA("TextLabel") and l.Text:find("^Don.t pin") and isShown(l) then
			local b = l
			while b and b ~= LP.PlayerGui and not b:IsA("GuiButton") do b = b.Parent end
			if b and b ~= LP.PlayerGui then
				log("INFO quest pin popup: Don't pin")
				pressButton(b)
				task.wait(0.5)
			end
		elseif l:IsA("TextLabel") and l.TextTransparency < 0.5 and (l.Text:find("^Click to continue") or l.Text:find("^Tap to continue")) and isShown(l) then
			local b = l
			while b and b ~= LP.PlayerGui and not b:IsA("GuiButton") do b = b.Parent end
			if b == LP.PlayerGui then -- the label is not inside a button: use the screen-sized button of the same window
				local sg = l:FindFirstAncestorWhichIsA("ScreenGui")
				b = nil
				for _, c in sg and sg:GetDescendants() or {} do
					if c:IsA("GuiButton") and c.Visible and c.AbsoluteSize.X * c.AbsoluteSize.Y > view.X * view.Y * 0.5 then b = c break end
				end
			end
			if b then
				log("INFO popup dismissed", b:GetFullName():sub(-70))
				pressButton(b)
				task.wait(0.5)
			else
				log("INFO popup has no button", l:GetFullName():sub(-70))
			end
		end
	end
end
task.spawn(function()
	while alive do
		local ok, err = xpcall(dismissPopups, debug.traceback)
		if not ok then log("ERROR popups", err) task.wait(3) end
		task.wait(1)
	end
end)

-- ===== AUTO BOSS FARM =====
-- Repeats a cleared world boss for its drops (repeat clears: gold + the NEXT world's fruit, e.g. the Pirate boss gives Elemental Fruit). Verified 2026-11-30:
-- ChallengeBoss:InvokeServer(worldId) is refused from far away (returned false at 7900 studs) and works within ~12 studs of the gate (Workspace.Maps.*.BossGate,
-- attribute WorldId); Overworld_Travel:InvokeServer(worldId) moves us to a world. After a fight MatchResults_OutcomeBanner fires ("victory"/"defeat") and the
-- results vote is MatchResults_SetVote("lobby", ticket 1). A boss results screen only offers Return and Next World (no retry, owner 2026-11-30), so every fight
-- goes back to the overworld (a retry vote was tried and refused: "retry did not start a new fight"). The chest must be claimed before leaving. ClientHubWarpService.Warp("WorldBoss") moves us next to the gate (Gilbert: 217 -> 66 studs).
local bs = Tabs.Farm:AddLeftGroupbox("Auto Boss Farm", "skull")
QX.card(bs, "boss", { "AutoBoss" }, { "Boss" }, function() return ("Wins %d | Losses %d"):format(QX.stats.bossWon or 0, QX.stats.bossLost or 0) end)
bs:AddToggle("AutoBoss", { Text = "Auto Boss Farm", Default = false })
bs:AddDropdown("BossWorld", { Text = "Boss", Icons = NATIVE and QX.WI or nil, Labels = QX.WL, Values = { "alien", "pirate", "ninja", "city", "ant" }, Default = 2 })
local bossHold = false -- true while Auto Boss owns the character in the overworld: the farm must not pull us off the gate between steps (it did after every Return)
Toggles.AutoBoss:OnChanged(function()
	if Toggles.AutoBoss.Value and Toggles.AutoRaid.Value then QX.off("AutoRaid") end
	bossHold = Toggles.AutoBoss.Value and game.PlaceId == OVERWORLD_PLACE
	raidBusy = bossHold
end)
Toggles.AutoRaid:OnChanged(function() if Toggles.AutoRaid.Value and Toggles.AutoBoss.Value then QX.off("AutoBoss") end end)

local bossOutcome -- { kind, at } of the newest MatchResults_OutcomeBanner
task.spawn(function()
	local g = bind()
	local ev = g.N and g.N.MatchResults_OutcomeBanner
	if not ev then log("ERROR boss: MatchResults_OutcomeBanner not found") return end
	ev.OnClientEvent:Connect(function(kind)
		bossOutcome = { kind = tostring(kind), at = os.clock() }
		log("INFO match outcome", tostring(kind))
	end)
end)

local function enemyCount(g)
	local n = 0
	local ok, err = pcall(function()
		local me
		for i, v in g.world:query(g.C.Player) do if v == LP then me = i break end end
		for i in g.world:query(g.C.CharacterModel):with(g.C.Targetable, g.C.Team):without(g.C.Sealed) do
			if g.TU.areEntitiesHostile(me, i) then n += 1 end
		end
	end)
	if not ok then log("ERROR boss enemyCount", err) end
	return n
end

local function bossGate(world)
	for _, d in workspace.Maps:GetDescendants() do
		if d.Name == "BossGate" and d:GetAttribute("WorldId") == world then return d end
	end
end

local bossWins, bossBlockedUntil, bossArrivedAt = 0, 0, os.clock()
local bossLosses, questStartedBoss, bossRetryAt = 0, false, 0 -- Auto Quest fallback: two losses in a row stop its boss attempts for 10 min while it levels up
-- Every boss fight is a new place and the hub reloads in it, so the counter has to live in a file (seen 2026-12-04: two Ant King defeats both logged "losses in a row 1").
-- File: "<losses> <retry-at os.time()>".
QX.lossFile = ("AnimeChampionsX/boss_losses_%d.txt"):format(LP.UserId)
function QX.saveLosses(n, retryEpoch) pcall(writefile, QX.lossFile, ("%d %d"):format(n, retryEpoch or 0)) end
do
	local l, r = (isfile(QX.lossFile) and readfile(QX.lossFile) or ""):match("^(%d+) (%d+)$")
	if l then
		bossLosses = tonumber(l)
		if tonumber(r) > os.time() then bossRetryAt = os.clock() + (tonumber(r) - os.time()) end
	end
end
local questBossKill -- { qid, world, target } while Auto Quest repeats a world boss for a "kill <boss> N times" step
-- The hub reloads in every new place, but the saved Auto Boss toggle comes back ON: without this "Auto Quest started the boss" was lost, the boss of an already cleared world
-- kept running and its walk to the gate blocked the farm (GilbertXII 2026-12-02, "boss could not reach the gate" every 78 s). Written when Auto Quest starts the boss, cleared when it stops.
function QX.markBoss(mode, qid, world, target)
	pcall(writefile, QX.bossFile, mode and ("%s %s %s %d %d"):format(mode, qid, world, target, os.time()) or "")
end
do
	local mode, qid, world, target, t = (isfile(QX.bossFile) and readfile(QX.bossFile) or ""):match("^(%S+) (%S+) (%S+) (%d+) (%d+)$")
	if mode and os.time() - tonumber(t) < 3600 then
		if mode == "frontier" then questStartedBoss = true else questBossKill = { qid = qid, world = world, target = tonumber(target) } end
	end
end
local function bossStep()
	local g = bind()
	if not (g.N and g.world and g.C and g.TU) then return end
	local world = Options.BossWorld.Value
	if game.PlaceId == RAID_PLACE then
		FS.need()
		if not bossOutcome then return end
		local o = bossOutcome
		bossOutcome = nil
		if o.kind == "victory" then bossWins += 1 bossLosses = 0 else bossLosses += 1 end
		QX.saveLosses(bossLosses)
		log("INFO boss result", o.kind, "wins", bossWins, "losses in a row", bossLosses)
		setBit("raid", ("Boss: %d wins"):format(bossWins))
		-- the chest spawns some seconds after the result and must be claimed BEFORE leaving (owner, 2026-11-30)
		local chestDeadline, handled = os.clock() + 30, 0
		repeat
			task.wait(2)
			handled = claimChests(g)
		until handled > 0 or os.clock() > chestDeadline
		if handled > 0 then task.wait(2.5) claimChests(g) end -- a second chest (big) can spawn just after the first
		if handled == 0 and o.kind == "victory" then log("ERROR boss no chest appeared within 30 s") end -- a defeat has no chest
		task.wait(3) -- rewards settle
		reportRun("Boss", world:sub(1, 1):upper() .. world:sub(2) .. " boss", "Boss", o.kind == "victory")
		if (questStartedBoss or questBossKill) and bossLosses >= 2 then -- Auto Quest cannot beat this boss yet: stop here, farm and level up, try again later
			Toggles.AutoBoss:SetValue(false)
			bossRetryAt, bossLosses = os.clock() + 600, 0
			QX.saveLosses(0, os.time() + 600)
			log("INFO quest: lost the boss twice, leveling up for 10 min before the next try")
		end
		g.N.MatchResults_SetVote:FireServer("lobby", 1) -- Return
	elseif game.PlaceId == OVERWORLD_PLACE then
		if os.clock() < bossBlockedUntil then return end
		if Toggles.AutoFeed.Value and os.clock() - bossArrivedAt < 25 then return end -- leave time for Auto Feed
		local root = hrp()
		if not root then return end
		QX.applyTeam("boss:" .. world) -- Auto Teams: the team set for this boss (swaps only between fights)
		raidBusy = true -- the farm must not drag us away while we walk to the gate
		setBit("raid", "Boss: walking to the " .. world .. " gate")
		local gate = bossGate(world)
		if not gate or flatDist(gate:GetPivot().Position, root.Position) > 400 then
			local ok, err = pcall(g.N.Overworld_Travel.InvokeServer, g.N.Overworld_Travel, world)
			if not ok then log("ERROR boss travel", err) end
			task.wait(4)
			gate = bossGate(world)
			root = hrp()
		end
		if not (gate and root) then log("ERROR boss gate not found for", world) bossBlockedUntil = os.clock() + 60 return end
		local pos = gate:GetPivot().Position
		if flatDist(pos, root.Position) > 40 then -- warp next to the gate; walking below is only the fallback if the warp is on cooldown or refused
			local okw, werr = xpcall(require(game:GetService("ReplicatedStorage").Client.services.ClientHubWarpService).Warp, debug.traceback, "WorldBoss", function() end)
			if not okw then log("ERROR boss warp", werr) end
			for _ = 1, 8 do
				task.wait(1)
				root = hrp() or root
				if flatDist(pos, root.Position) <= 40 then break end
			end
		end
		for _ = 1, 14 do -- script teleports over ~50 studs are refused, so close the last distance in hops (no walking)
			root = hrp() or root
			local d = Vector3.new(pos.X - root.Position.X, 0, pos.Z + 12 - root.Position.Z)
			if flatDist(pos, root.Position) <= 16 or d.Magnitude < 1 then break end
			QX.hop(root, root.Position + d.Unit * math.min(35, d.Magnitude))
			task.wait(0.4)
		end
		if flatDist(pos, root.Position) > 25 then log("ERROR boss could not reach the gate, distance", math.floor(flatDist(pos, root.Position))) bossBlockedUntil = os.clock() + 60 return end
		if not Toggles.AutoBoss.Value then raidBusy = false return end -- switched off while we walked (a finished daily gave it back): do not start one more fight
		local ok, res = pcall(g.N.ChallengeBoss.InvokeServer, g.N.ChallengeBoss, world)
		log("INFO boss challenge", world, tostring(ok), tostring(res))
		if not (ok and res) then bossBlockedUntil = os.clock() + 120 return end
		task.wait(20) -- the teleport into the fight
	end
end
task.spawn(function()
	waitReady()
	while alive do
		-- Also finish a boss/raid results screen when no raid feature is on but the hub is farming (a daily gave Auto Boss back, then one more fight ended with nobody to press Return: stuck 7 h, 2026-12-02)
		local orphan = game.PlaceId == RAID_PLACE and bossOutcome ~= nil and os.clock() - bossOutcome.at > 8 and not QX.inTower and not Toggles.AutoRaid.Value and (Toggles.SmartFarm.Value or Toggles.AutoFarm.Value or Toggles.AutoDailies.Value or Toggles.AutoQuest.Value)
		if Toggles.AutoBoss.Value or orphan then
			bossHold = game.PlaceId == OVERWORLD_PLACE
			raidBusy = bossHold
			local ok, err = xpcall(bossStep, debug.traceback)
			raidBusy = bossHold and Toggles.AutoBoss.Value
			if not ok then log("ERROR boss", err) task.wait(3) end
		end
		task.wait(3)
	end
end)

-- ===== AUTO TOWER (Infinite Tower) =====
-- Verified live 2026-12-04 (Lobsterlegs55): Network.Tower_Start:InvokeServer("infinite") returns true and teleports into a RAID_PLACE run; the team fights by itself
-- (Auto) until it is knocked out, floors pay as they are cleared. At the end Network.Tower_Result fires { rewards = {{kind,itemId,amount}}, newBest, runId }; the infinite
-- tower pays first clears only (no claim step), so a run that is not a new best pays nothing; the next run starts at once, 3 fails in a row rest. Return = MatchResults_SetVote("lobby", 1).
-- Elemental Tower (2026-12-06, docs/features/auto-tower.md): Tower_Start("elemental"); 50 floors, one element for the whole week; Tower_Result carries `claim` = { claimed, block, claimsLeft },
-- Tower_Claim(runId) pays tower coins + boss-floor items, uses 1 of 3 claims a day and tires the 5 units of that run until the daily reset (a tired unit blocks the next start).
QX.tw = Tabs.Tower:AddLeftGroupbox("Auto Tower", "landmark")
QX.tw:AddToggle("AutoTower", { Text = "Auto Tower", Default = false, Tooltip = "Climbs the Infinite Tower again and again. Floors you have not reached before pay gems, Stat Rerolls and Vouchers; a run that does not beat your best is a fail (3 in a row = a long rest, set below). Turns Auto Raid and Auto Boss off." })
QX.tw:AddToggle("AutoElemental", { Text = "Auto Elemental Tower", Default = false, Tooltip = "Climbs the weekly Elemental Tower, claims the rewards (tower coins, boss items) and then rests until the daily reset, because a claim tires the team. Runs before the Infinite Tower when both are on. Turns Auto Raid and Auto Boss off." })
for _, id in { "AutoTower", "AutoElemental" } do
	Toggles[id]:OnChanged(function()
		if Toggles[id].Value then
			if Toggles.AutoRaid.Value then QX.off("AutoRaid") end
			if Toggles.AutoBoss.Value then QX.off("AutoBoss") end
		end
	end)
end
for _, id in { "AutoRaid", "AutoBoss" } do
	Toggles[id]:OnChanged(function()
		if Toggles[id].Value then
			if Toggles.AutoTower.Value then QX.off("AutoTower") end
			if Toggles.AutoElemental.Value then QX.off("AutoElemental") end
		end
	end)
end
QX.tw:AddDropdown("TowerRest", { Text = "Rest after 3 fails", Values = { "1 hour", "3 hours", "6 hours", "12 hours", "24 hours" }, Default = 3 })
QX.towerFile = ("AnimeChampionsX/tower_next_%d.txt"):format(LP.UserId) -- "<os.time() before which no new run starts> <fails in a row>" (every run is a new place, so memory is lost)
QX.elFile = ("AnimeChampionsX/elemental_next_%d.txt"):format(LP.UserId) -- same format, for the Elemental Tower
function QX.towerState(file)
	file = file or QX.towerFile
	local a, b = (isfile(file) and readfile(file) or ""):match("^(%d+) ?(%d*)")
	return tonumber(a) or 0, tonumber(b) or 0
end
function QX.untilReset() -- seconds to the next daily reset (claims and tiredness are per day)
	local ok, t = pcall(function()
		local n = workspace:GetServerTimeNow()
		return require(game:GetService("ReplicatedStorage").Config.Quests.Dailies).nextResetAt(n) - n
	end)
	return ok and type(t) == "number" and t > 0 and math.ceil(t) + 5 or 6 * 3600
end
function QX.elementalTired(g) -- any equipped unit tired today: the server refuses the start
	local ok, res = pcall(function()
		local fat, day = g.Data:get("TowerFatigue"), require(game:GetService("ReplicatedStorage").Config.Quests.Dailies).currentDay(workspace:GetServerTimeNow())
		if type(fat) ~= "table" or fat.day ~= day or type(fat.uids) ~= "table" then return false end
		for _, uid in g.Data:get("EquippedChampions") or {} do if fat.uids[uid] then return true end end
		return false
	end)
	return ok and res
end
-- "retry" is what the results screen's Retry sends (the game offers it for towers unless the result says noRetry or an Elemental claim was taken), "lobby" is Return.
-- Each vote is sent ONCE: the game's own client treats a second identical vote as taking it back (castVote), and a repeated one here was followed by an extra run (live 2026-12-06).
-- If the results are still open 12 s later the vote is sent once more, and a retry that still does nothing after 24 s becomes a lobby vote.
function QX.towerVote(g, vote)
	local t0 = os.clock()
	local sends = 0
	while resultsOver and game.PlaceId == RAID_PLACE and alive and os.clock() - t0 < 24 do
		if sends == 0 or (os.clock() - t0 > 12 * sends) then
			sends += 1
			log("INFO tower vote", vote, "send", sends)
			g.N.MatchResults_SetVote:FireServer(vote, 1)
			if vote == "lobby" and sends >= 3 then return end
		end
		task.wait(0.5)
	end
	if resultsOver and game.PlaceId == RAID_PLACE and vote == "retry" then
		log("ERROR tower retry did nothing for 24 s, returning instead")
		g.N.MatchResults_SetVote:FireServer("lobby", 1)
	end
end
function QX.towerReport(title, items, newBest) -- Discord report of a tower run: rewards listed as drops, floor from the last results snapshot
	for _, it in items or {} do if it.itemId then runDrops[it.itemId] = (runDrops[it.itemId] or 0) + (it.amount or 0) end end
	local floor = tostring(QX.lastActivity or ""):match("^tower_[^/]+/(%d+)$")
	reportRun("Tower", title, floor and ("Floor " .. floor .. (newBest and ", new best" or "")) or "-", nil)
end
task.spawn(function()
	local g = bind()
	local ev = g.N and g.N.Tower_Result
	if not ev then log("ERROR tower: Tower_Result not found") return end
	ev.OnClientEvent:Connect(function(p) QX.towerResult, QX.inTower = type(p) == "table" and p or { rewards = {} }, true end) -- inTower: the boss handler must not count a tower defeat as a boss loss
end)
task.spawn(function()
	waitReady()
	local lastWhy
	while alive do
		if Toggles.AutoTower.Value or Toggles.AutoElemental.Value or (QX.towerResult and game.PlaceId == RAID_PLACE) then -- the saved toggles of a new place can come back with Auto Tower off (priority had switched it), but a finished run must still be closed
			local ok, err = xpcall(function()
				local g = bind()
				if not (g.N and g.N.Tower_Start) then return end
				if game.PlaceId == RAID_PLACE then
					FS.need() -- the farm loop sends the team's attack orders; with Auto Farm / Smart Farm off nothing else asks for it (found 2026-12-06: tower run, team idle)
					local r = QX.towerResult
					if not r then return end
					QX.towerResult = nil
					if r.claim then -- Elemental Tower: the result offers a claim, pay it before leaving
						local c, file, vote = r.claim, QX.elFile, "lobby"
						local _, fails = QX.towerState(file)
						local wait = 0
						if c.claimed then
							wait = QX.untilReset()
						elseif c.block then
							log("INFO elemental no claim:", tostring(c.block), "claims left", tostring(c.claimsLeft))
							fails += 1
							if c.block ~= "no_floors" or fails >= 3 then wait, fails = QX.untilReset(), 0 else vote = "retry" end -- tired / no claims left: nothing more today; 3 wiped runs in a row: give up for today; else try again at once
						else
							local okc, res = pcall(g.N.Tower_Claim.InvokeServer, g.N.Tower_Claim, r.runId)
							local paid = {}
							for _, it in (okc and type(res) == "table" and res.paid) or {} do paid[#paid + 1] = ("%s x%s"):format(tostring(it.itemId), tostring(it.amount)) end
							log("INFO elemental claim", tostring(okc), okc and type(res) == "table" and tostring(res.claim and res.claim.claimed) or tostring(res), table.concat(paid, ", "))
							if not okc then log("ERROR elemental claim", tostring(res)) end
							wait, fails = QX.untilReset(), 0 -- the claim tired this team
							setBit("raid", "Elemental: claimed " .. table.concat(paid, ", "))
							if okc and type(res) == "table" then c.paidItems = res.paid end
						end
						pcall(writefile, file, ("%d %d"):format(os.time() + wait, fails))
						QX.towerReport("Elemental Tower", c.paidItems, false)
						task.wait(2)
						QX.towerVote(g, vote)
						return
					end
					local gems = 0
					for _, it in r.rewards or {} do if it.itemId == "gems" then gems += it.amount end end
					log("INFO tower result", "newBest", tostring(r.newBest), "gems", gems, "run", tostring(r.runId))
					local _, fails = QX.towerState()
					fails = r.newBest and 0 or fails + 1
					local wait = 0 -- no pause between runs (owner 2026-12-06); only 3 fails in a row rest
					if fails >= 3 then
						wait = (tonumber(tostring(Options.TowerRest.Value):match("^(%d+)")) or 6) * 3600
						fails = 0
						log("INFO tower failed 3 times in a row, resting", wait // 3600, "h")
					end
					pcall(writefile, QX.towerFile, ("%d %d"):format(os.time() + wait, fails))
						QX.towerReport("Infinite Tower", r.rewards, r.newBest)
					setBit("raid", ("Tower: finished, +%d gems%s"):format(gems, r.newBest and " (new best)" or ""))
					task.wait(2) -- rewards settle before leaving
					QX.towerVote(g, wait == 0 and "retry" or "lobby")
				elseif game.PlaceId == OVERWORLD_PLACE and not raidBusy then
					local which, file = "infinite", QX.towerFile
					if Toggles.AutoElemental.Value and os.time() >= QX.towerState(QX.elFile) then
						QX.applyTeam("tower:elemental") -- Auto Teams: this tower's team first (it may be the one without tired units)
						if QX.elementalTired(g) then
							pcall(writefile, QX.elFile, ("%d 0"):format(os.time() + QX.untilReset()))
							log("INFO elemental: a unit of the team is tired, resting until the daily reset")
						else
							which, file = "elemental", QX.elFile
						end
					end
					if which == "infinite" and not Toggles.AutoTower.Value then
						setBit("raid", ("Elemental: resting, next run in %d min"):format(math.ceil((QX.towerState(QX.elFile) - os.time()) / 60)))
						return
					end
					local nextAt = QX.towerState(file)
					if os.time() < nextAt then setBit("raid", ("Tower: resting, next run in %d min"):format(math.ceil((nextAt - os.time()) / 60))) return end
					QX.applyTeam("tower:" .. which)
					local ok2, started, why = pcall(g.N.Tower_Start.InvokeServer, g.N.Tower_Start, which)
					log("INFO tower start", which, tostring(ok2), tostring(started), tostring(why))
					if not (ok2 and started) then
						pcall(writefile, file, ("%d %d"):format(os.time() + 600, select(2, QX.towerState(file)))) -- refused (locked, busy): do not hammer the remote
						if why ~= lastWhy then lastWhy = why log("ERROR tower refused", tostring(why)) end
					else
						setBit("raid", "Tower: climbing")
						task.wait(30)
					end
				end
			end, debug.traceback)
			if not ok then log("ERROR tower", err) task.wait(3) end
		end
		task.wait(3)
	end
end)

-- ===== RESULTS WATCHDOG (every mode) =====
-- Whatever ran (raid, boss, mission, tower), a results screen that is still open after a few minutes means its own handler missed it (seen 2026-12-05: a tower result
-- stared at for 12 min because the saved toggles of the new place had Auto Tower off). The vote "lobby" is what Return sends; it is repeated every 30 s until the place
-- changes, so a refused vote (cooldown, busy) is simply tried again. 90 s for the tower, 420 s for the rest (a raid's boss stage also shows a banner, then fights ~5 min).
task.spawn(function()
	waitReady()
	local g = bind()
	local at, warned
	local function mark() at, warned = os.clock(), false end
	if g.N and g.N.MatchResults_OutcomeBanner then g.N.MatchResults_OutcomeBanner.OnClientEvent:Connect(mark) end
	if g.N and g.N.Tower_Result then g.N.Tower_Result.OnClientEvent:Connect(mark) end
	if g.N and g.N.Gamemode_RunReset then g.N.Gamemode_RunReset.OnClientEvent:Connect(function() at = nil end) end -- a Retry starts a new run
	local lastVote = 0
	while alive do
		if game.PlaceId == RAID_PLACE and at then
			local age = os.clock() - at
			if age > (QX.inTower and 90 or 420) and os.clock() - lastVote > 30 then
				lastVote = os.clock()
				if not warned then warned = true log("ERROR results screen stuck", math.floor(age), "s, returning to the overworld") end
				pcall(g.N.MatchResults_SetVote.FireServer, g.N.MatchResults_SetVote, "lobby", 1)
			end
		end
		task.wait(5)
	end
end)

-- ===== AUTO QUEST =====
-- Works through the main quest lines of every open world (lines that are not postWorld), in world order, then the frontier world's boss. See docs/features/auto-quest.md.
-- Verified 2026-11-30: AcceptNpcQuest:InvokeServer(npcId, questId) works from anywhere; ClaimQuest:InvokeServer(questId) pays; Overworld_Travel moves between worlds.
-- Done by this step: accept, claim, kill / event objectives (Auto Farm in the quest's world), boss objective (Auto Boss on the frontier world).
-- NOT automated yet (UNVERIFIED how): mission, find, collect, equip, repair, discover, stat, meet, flag, pass. A quest that needs one is skipped for 10 min and logged once.
-- A kill/event quest whose counter does not move for 6 min is skipped for 30 min.
local qa = Tabs.Quests:AddLeftGroupbox("Auto Quest", "scroll")
QX.card(qa, "quest", { "AutoQuest", "AutoSideQuest" }, { "Quest", "Side quests" }, function() local st = QX.stats return ("Claimed %d | Missions %d/%d won"):format(st.questClaimed or 0, st.missionWon or 0, (st.missionWon or 0) + (st.missionLost or 0)) end)
qa:AddToggle("AutoQuest", { Text = "Auto Quest", Default = false, Tooltip = "Accepts and claims the main quest of each world, farms the kills they ask for, then fights the world boss. When every world is done it carries on with the other quest lines. Quests it cannot do yet are skipped. Turns Auto Raid and Auto Boss off." })
qa:AddToggle("QuestBosses", { Text = "Fight world bosses", Default = false, Tooltip = "Off: Auto Quest only farms the enemies its quests ask for. On: when no quest is left in a world it also fights that world's boss, which opens the next world, and repeats a boss for a 'defeat the boss N times' step." })
qa:AddToggle("QuestPayPortals", { Text = "Pay for boss portals", Default = false, Tooltip = "Lets Auto Quest repair the next boss portal with gold (ninja 300k, city 3M, ant 12M) so it can fight the boss. Off: it stops and tells you the price." })
qa:AddToggle("AutoSideQuest", { Text = "Auto Side Quest", Default = false, Tooltip = "Does the quest lines that are not a world's main line (earlier world first), with the same steps as Auto Quest. Quests that need a game pass are skipped. Turns Auto Quest, Auto Raid and Auto Boss off." })
Toggles.AutoSideQuest:OnChanged(function()
	if not Toggles.AutoSideQuest.Value then questWant = nil if not Toggles.AutoQuest.Value and env.ACXQuestAAOff then env.ACXQuestAAOff() end end
	if Toggles.AutoSideQuest.Value then
		if Toggles.AutoQuest.Value then QX.off("AutoQuest") end
		if Toggles.AutoRaid.Value then QX.off("AutoRaid") end
		if Toggles.AutoBoss.Value then QX.off("AutoBoss") end
	end
end)
Toggles.AutoQuest:OnChanged(function()
	if not Toggles.AutoQuest.Value then questWant = nil if not Toggles.AutoSideQuest.Value and env.ACXQuestAAOff then env.ACXQuestAAOff() end end
	if Toggles.AutoQuest.Value then
		if Toggles.AutoSideQuest.Value then QX.off("AutoSideQuest") end
		if Toggles.AutoRaid.Value then QX.off("AutoRaid") end
		if Toggles.AutoBoss.Value then QX.off("AutoBoss") end
	end
end)
Toggles.AutoRaid:OnChanged(function()
	if Toggles.AutoRaid.Value and Toggles.AutoQuest.Value then QX.off("AutoQuest") end
	if Toggles.AutoRaid.Value and Toggles.AutoSideQuest.Value then QX.off("AutoSideQuest") end
end)
-- ===== SMART FARM =====
-- Which world farms best differs per account (team strength, unlocked worlds), so nothing is hard-coded: the hub tests every world it can enter for SMART_TEST_SECONDS
-- each (kills, gems and gold per minute from the save), keeps the numbers per account in AnimeChampionsX/smartfarm_<UserId>.json (workspace only, never committed),
-- and farms the best one for the chosen goal. Tests repeat after 12 h or with the button. Measured on one account 2026-11-30 (100 s each): gems/min city 95, ninja 103,
-- pirate 82, alien 76; gold/min city 12,048, ninja 4,760, pirate 2,014, alien 1,057 - the winners were close for gems and far apart for gold.
do -- own scope: the file is close to Luau's 200-locals limit for the main chunk
local SMART_WORLDS = { "alien", "pirate", "ninja", "city", "ant" }
local SMART_TEST_SECONDS, SMART_RETEST_AFTER = 75, 12 * 3600
local smartFile = ROOT .. "/smartfarm_" .. LP.UserId .. ".json"
local smartData = {} -- { at = os.time(), worlds = { city = { kills, gems, gold } per minute } }
do
	local okj, data = pcall(function() return isfile(smartFile) and game:GetService("HttpService"):JSONDecode(readfile(smartFile)) end)
	if okj and type(data) == "table" and type(data.worlds) == "table" then smartData = data end
end
local sf = Tabs.Farm:AddLeftGroupbox("Smart Farm", "gem")
QX.card(sf, "smart", { "SmartFarm" }, { "Smart Farm" })
sf:AddToggle("SmartFarm", { Text = "Smart Farm", Default = false, Tooltip = "Tests every world you can enter (about 75 s each, once every 12 h), then farms the best one for the goal below with Auto Farm. Lowest HP first. Turns Auto Raid, Auto Boss and the quest toggles off." })
sf:AddDropdown("SmartGoal", { Text = "Goal", Values = { "Gems", "Gold", "Unit XP", "Evo item" }, Default = 1 })
sf:AddDropdown("SmartEvo", { Text = "Evo item", Values = { "Ki Shard (Goku)", "Shattered Earring (Sorcerer)" }, Default = 1 })
local smartRetest = false
local function evoTarget() -- "ki_shard" | "shattered_earring" | nil
	if not (Toggles.SmartFarm.Value and Options.SmartGoal.Value == "Evo item") then return nil end
	return Options.SmartEvo.Value:find("Earring") and "shattered_earring" or "ki_shard"
end
-- The earrings are in the chest of the overworld Spirit User (Worlds.city camps.spirit_user.boss: chest 1-2 earrings + gems, gold and city fruit, respawn 300 s), NOT the gate boss.
-- Verified live 2026-12-01: EngagePack on its pack wakes it (48k HP, about 75 s with the team re-engaging every 1.5 s), it dies, a "Chest" appears next to the camp, OpenChest(ChestId) paid 2 earrings.
-- The farm skips OverworldBoss entities on purpose, so this fights it itself and pauses the farm meanwhile.
local function evoBossFight(g)
	local boss, pack
	for i, v in g.world:query(g.C.OverworldBoss) do
		if v.worldId == "city" then boss, pack = i, g.Packs.packOf(i) end
	end
	if not (boss and pack) then return false end
	local root = hrp()
	local cen = g.Packs.activeCentroid(pack)
	if not (root and cen) then return false end
	raidBusy = true -- the farm must not drag the team to other packs meanwhile
	local okf, errf = xpcall(function()
		setBit("raid", "Smart Farm: fighting the Spirit User")
		for _ = 1, 40 do -- script teleports over ~50 studs are refused, so close in with hops
			root = hrp() or root
			local d = Vector3.new(cen.X - root.Position.X, 0, cen.Z - root.Position.Z)
			if d.Magnitude <= 60 then break end
			QX.hop(root, root.Position + d.Unit * math.min(35, d.Magnitude - 55))
			task.wait(0.4)
		end
		local t0 = os.clock()
		while os.clock() - t0 < 120 and Toggles.SmartFarm.Value and game.PlaceId == OVERWORLD_PLACE do
			local okh, hp = pcall(function() return g.world:get(boss, g.C.CurrentHealth) end)
			if not okh or not hp or hp <= 0 then break end -- the entity is gone once it is dead
			g.N.EngagePack:FireServer(g.rep:get_server_entity(pack))
			task.wait(1.5)
		end
		log("INFO evo boss fight ended after", math.floor(os.clock() - t0), "s")
		task.wait(3) -- the chest appears a moment after the kill
		claimChests(g)
	end, debug.traceback)
	raidBusy = false
	if not okf then log("ERROR evo boss fight", errf) end
	return true
end
sf:AddButton("Test worlds again", function() smartRetest = true end)
local function smartCurrentWorld()
	local root = hrp()
	if not root then return nil end
	local best, bestD
	for _, w in SMART_WORLDS do
		local gate = bossGate(w)
		if gate then
			local d = flatDist(gate:GetPivot().Position, root.Position)
			if not bestD or d < bestD then best, bestD = w, d end
		end
	end
	return best
end
Toggles.SmartFarm:OnChanged(function()
	if Toggles.SmartFarm.Value then
		for _, n in { "AutoRaid", "AutoBoss", "AutoQuest", "AutoSideQuest" } do
			if Toggles[n] and Toggles[n].Value then QX.off(n) end
		end
		raidBusy = false
	else
		setBit("raid", "")
	end
end)
for _, n in { "AutoRaid", "AutoBoss", "AutoQuest", "AutoSideQuest" } do
	Toggles[n]:OnChanged(function() if Toggles[n].Value and Toggles.SmartFarm.Value then QX.off("SmartFarm") end end)
end
local function smartTravel(g, world) -- true when the game moved us (it answers with the arrival CFrame); a refusal (world locked) answers with something else
	local ok, res = pcall(g.N.Overworld_Travel.InvokeServer, g.N.Overworld_Travel, world)
	if not ok then log("ERROR smart farm travel", world, tostring(res)) return false end
	return typeof(res) == "CFrame"
end
local function smartBest(goal) -- world with the highest rate for the goal, nil when nothing has been measured
	local key, best, bestV = goal == "Gold" and "gold" or goal == "Unit XP" and "xp" or "gems", nil, -1
	for w, r in smartData.worlds or {} do
		if type(r) == "table" and (r[key] or 0) > bestV then best, bestV = w, r[key] or 0 end
	end
	return best, bestV
end
do -- self-check
	local keep = smartData
	smartData = { worlds = { a = { gems = 5, gold = 9 }, b = { gems = 7, gold = 1 } } }
	assert(smartBest("Gems") == "b" and smartBest("Gold") == "a")
	smartData = { worlds = { a = { gems = 9, xp = 3 }, b = { gems = 1, xp = 8 } } }
	assert(smartBest("Unit XP") == "b" and smartBest("Gems") == "a")
	smartData = { worlds = {} }
	assert(smartBest("Gems") == nil)
	smartData = keep
end
local smartBlockedUntil = 0
local function smartStep()
	local g = bind()
	if not (g.N and g.Data) then return end
	local function counters()
		local st, it = g.Data:get("Stats") or {}, g.Data:get("Items") or {}
		local ch, xp = g.Data:get("Champions") or {}, 0
		for _, uid in g.Data:get("EquippedChampions") or {} do xp += ch[uid] and ch[uid].total_xp or 0 end -- the team's total XP: only the equipped units gain kill XP
		return st.TotalKills or 0, it.gems or 0, it.gold or 0, xp
	end
	local evo = evoTarget()
	if evo then -- fixed world, no benchmark: the drop only exists there
		local world = evo == "shattered_earring" and "city" or "alien"
		setBit("raid", ("Smart Farm: %s in %s (have %d)"):format(evo == "ki_shard" and "Ki Shard" or "Shattered Earring", world, (g.Data:get("Items") or {})[evo] or 0))
		if smartCurrentWorld() ~= world then
			log("INFO smart farm: going to", world, "for", evo)
			if smartTravel(g, world) then task.wait(4) else log("ERROR smart farm: could not enter", world) smartBlockedUntil = os.clock() + 60 end
		elseif evo == "shattered_earring" then
			if #game:GetService("CollectionService"):GetTagged("Chest") > 0 then claimChests(g) end -- a chest left over from before a reload
			evoBossFight(g)
		end
		return
	end
	local noXp = false -- numbers saved before the Unit XP goal existed have no xp: measure again once
	for _, r in smartData.worlds or {} do if type(r) == "table" and r.xp == nil then noXp = true end end
	if smartRetest or not smartData.at or os.time() - smartData.at > SMART_RETEST_AFTER or (Options.SmartGoal.Value == "Unit XP" and noXp) then
		smartRetest = false
		local results = {}
		for i, w in SMART_WORLDS do
			if not Toggles.SmartFarm.Value or game.PlaceId ~= OVERWORLD_PLACE then return end -- switched off or moved to a raid mid-test: keep the old numbers
			setBit("raid", ("Smart Farm: testing %s (%d/%d)"):format(w, i, #SMART_WORLDS))
			if smartTravel(g, w) then
				task.wait(8) -- arrive and let the team reach the first pack
				local k0, g0, o0, x0 = counters()
				local t0 = os.clock()
				task.wait(SMART_TEST_SECONDS)
				local k1, g1, o1, x1 = counters()
				local dt = os.clock() - t0
				results[w] = { kills = (k1 - k0) / dt * 60, gems = (g1 - g0) / dt * 60, gold = (o1 - o0) / dt * 60, xp = (x1 - x0) / dt * 60 }
				log(("INFO smart farm test %s: %.1f kills/min, %.0f gems/min, %.0f gold/min, %.0f team xp/min"):format(w, results[w].kills, results[w].gems, results[w].gold, results[w].xp))
			else
				log("INFO smart farm test", w, "skipped (cannot enter)")
			end
		end
		if next(results) then
			smartData = { at = os.time(), worlds = results }
			pcall(writefile, smartFile, game:GetService("HttpService"):JSONEncode(smartData))
		else
			smartBlockedUntil = os.clock() + 300
			log("ERROR smart farm: no world could be tested")
		end
	end
	local goal = Options.SmartGoal.Value
	local best, rate = smartBest(goal)
	if not best then setBit("raid", "Smart Farm: no results yet") return end
	setBit("raid", ("Smart Farm: %s in %s (%.0f/min)"):format(goal, best, rate))
	if smartCurrentWorld() ~= best then
		log("INFO smart farm: going to", best, "for", goal)
		if not smartTravel(g, best) then
			log("ERROR smart farm: could not enter", best)
			smartBlockedUntil = os.clock() + 60
		else
			task.wait(4)
		end
	end
end
task.spawn(function()
	waitReady()
	while alive do
		if Toggles.SmartFarm.Value and game.PlaceId == OVERWORLD_PLACE and os.clock() >= smartBlockedUntil then
			local ok, err = xpcall(smartStep, debug.traceback)
			if not ok then log("ERROR smart farm", err) task.wait(10) end
		end
		task.wait(5)
	end
end)

-- ===== AUTO DAILIES =====
-- The game picks three dailies a day (slots play / clear / grow). Today's are the lines QuestViewBuilder.buildLineSummary returns with .daily; headline.state is
-- "in_progress" until the goal is met, then "claimable" (ClaimQuest) and "claimed". Each daily has a driver: an existing automation that already does the job.
-- Never two at once (owner rule, 2026-11-30): a task BORROWS the automations - it records which of them are on, turns them all off, turns on only its driver,
-- and puts the recorded ones back when it ends. If the user flips one of them meanwhile, Auto Dailies stops and switches itself off instead of fighting.
local dq = Tabs.Quests:AddLeftGroupbox("Auto Dailies", "calendar-check")
QX.card(dq, "daily", { "AutoDailies" }, {}, function() return ("Dailies done %d"):format(QX.stats.dailies or 0) end)
dq:AddToggle("AutoDailies", { Text = "Auto Dailies", Default = false, Tooltip = "Does today's three daily quests one at a time and claims them (about 5,400 gems a day). It borrows the other automations for each task and puts them back after; if you switch one on or off yourself while it works, it stops." })
dq:AddToggle("DailySummon", { Text = "Do the summon daily (spends gems)", Default = false, Tooltip = "That daily needs 10 pulls (about 500 gems) on the banner chosen on the Summon tab and pays 1,800 gems. Off: it is skipped." })
local MANAGED = { "SmartFarm", "AutoFarm", "AutoRaid", "AutoBoss", "AutoQuest", "AutoSideQuest", "AutoFeed" }
local DD = { active = false, changing = false, abort = false, skip = {}, nextCheck = 0, mods = nil }
QX.DD = DD -- Auto Priority reads it
for _, n in MANAGED do
	Toggles[n]:OnChanged(function() if DD.active and not DD.changing then DD.abort = true end end)
end
local DAILY_SLOTS = { "play", "clear", "grow" }
local function dailyList() -- today's dailies in slot order: { id, qid, state }
	local RS = game:GetService("ReplicatedStorage")
	local m = DD.mods
	if not m then
		m = { CQ = require(RS.Client.services.ClientQuestService), Fusion = require(RS.Packages.Fusion), Quests = require(RS.Config.Quests), QVB = require(RS.Client.ui.quests.QuestViewBuilder) }
		DD.mods = m
	end
	local ctx, by = m.Fusion.peek(m.CQ.QuestContext), {}
	for _, line in m.Quests.getAllLines() do
		local ok, s = pcall(m.QVB.buildLineSummary, line, ctx)
		if ok and s and s.daily and s.headline then by[m.Quests.dailySlotOf(s.id) or ""] = { id = s.id, qid = s.headline.id, state = s.headline.state } end
	end
	local out = {}
	for _, slot in DAILY_SLOTS do if by[slot] then out[#out + 1] = by[slot] end end
	return out
end
local function dailyDriver(id) -- what does the job; observe = already running farm counts, nothing is borrowed
	if id == "daily_defeat" then return { observe = true, on = { "SmartFarm" }, seconds = 600 } end
	if id == "daily_camp_sweep" then return { on = {}, farm = true, world = "alien", want = { enemyId = "alien_warrior" }, seconds = 480 } end
	local bossWorld = id:match("^daily_rematch_(.+)$")
	if bossWorld then return { on = { "AutoBoss" }, boss = bossWorld, seconds = 600 } end
	if id == "daily_weekly_challenge" then return { on = { "AutoRaid" }, seconds = 900 } end
	if id == "daily_level_up" then return { on = { "AutoFeed" }, seconds = 90 } end
	if id == "daily_summon" then return { summon = true } end
	return nil
end
local function setToggles(list, value)
	for _, n in list do if Toggles[n].Value ~= value then Toggles[n]:SetValue(value) end end
end
local dailyFile = ROOT .. "/dailies_" .. LP.UserId .. ".json" -- the borrowed state; the hub reloads on every place change, so it has to survive a reload
local function dailyWatch(g, id, drv, snap, bossWas, t0) -- waits for the daily to finish, then gives the automations back
	DD.active, DD.abort = true, false
	local result = "timeout"
	while os.clock() - t0 < drv.seconds and Toggles.AutoDailies.Value and alive do
		if DD.abort then result = "aborted" break end
		if drv.farm then FS.need() end
		local st
		for _, d in dailyList() do if d.id == id then st = d.state end end
		if st ~= "in_progress" then result = st or "gone" break end
		task.wait(3)
	end
	DD.changing = true
	questWant = nil
	if result == "aborted" or not Toggles.AutoDailies.Value then
		setToggles(drv.on, false) -- the user took over: leave their choice alone, just stop what we started
		if result == "aborted" then Toggles.AutoDailies:SetValue(false) end
	else
		setToggles(MANAGED, false)
		Options.BossWorld:SetValue(bossWas)
		for n, was in snap do if was then Toggles[n]:SetValue(true) end end
	end
	task.wait(0.5)
	DD.changing, DD.active = false, false
	pcall(delfile, dailyFile)
	if result == "timeout" then DD.skip[id] = os.clock() + 1800 end
	log("INFO daily end", id, result)
	DD.nextCheck = os.clock() + 10
end
local function dailyStep(g)
	local list = dailyList()
	local pending
	for _, d in list do
		if d.state == "claimable" then pcall(g.N.ClaimQuest.InvokeServer, g.N.ClaimQuest, d.qid) log("INFO daily claimed", d.id) end
		if not pending and d.state == "in_progress" and not (DD.skip[d.id] and os.clock() < DD.skip[d.id]) then pending = d end
	end
	if not pending then
		local all = #list > 0
		for _, d in list do if d.state ~= "claimed" and d.state ~= "claimable" then all = false end end
		if all then pcall(g.N.ClaimDailyBonus.InvokeServer, g.N.ClaimDailyBonus) end
		DD.nextCheck = os.clock() + 120
		return
	end
	local drv = dailyDriver(pending.id)
	if not drv then DD.skip[pending.id] = os.clock() + 3600 log("INFO daily skipped (no driver)", pending.id) return end
	local function state() -- current state of this daily
		for _, d in dailyList() do if d.id == pending.id then return d.state end end
	end
	if drv.summon then
		local gems = (g.Data:get("Items") or {}).gems or 0
		if not Toggles.DailySummon.Value or gems < 700 then DD.skip[pending.id] = os.clock() + 1800 log("INFO daily summon skipped", "toggle", tostring(Toggles.DailySummon.Value), "gems", gems) return end
		local ok, res = pcall(g.N.PullFromBanner.InvokeServer, g.N.PullFromBanner, Options.SummonBanner.Value, 10)
		log("INFO daily summon", tostring(ok), typeof(res))
		DD.skip[pending.id] = os.clock() + 600 -- the counter updates a moment later; do not pull twice
		return
	end
	if drv.observe and (Toggles.SmartFarm.Value or Toggles.AutoFarm.Value or Toggles.AutoQuest.Value or Toggles.AutoSideQuest.Value) then
		return -- a farm is already running in the overworld: its kills count, nothing to borrow
	end
	-- take over
	local snap, bossWas = {}, Options.BossWorld.Value
	for _, n in MANAGED do snap[n] = Toggles[n].Value end
	if (snap.AutoRaid and raidBusy) or require(game:GetService("ReplicatedStorage").Packages.Fusion).peek(require(game:GetService("ReplicatedStorage").Client.services.ClientLobbyService).CurrentLobby) ~= nil then return end -- a raid is being started: wait for it
	log("INFO daily start", pending.id)
	DD.active, DD.abort, DD.changing = true, false, true
	setToggles(MANAGED, false)
	questWant = drv.want
	if drv.boss then Options.BossWorld:SetValue(drv.boss) end
	task.wait(0.5)
	if drv.world then pcall(g.N.Overworld_Travel.InvokeServer, g.N.Overworld_Travel, drv.world) task.wait(4) end
	setToggles(drv.on, true)
	task.wait(0.5)
	DD.changing = false
	pcall(writefile, dailyFile, game:GetService("HttpService"):JSONEncode({ id = pending.id, snap = snap, bossWas = bossWas, at = os.time() }))
	dailyWatch(g, pending.id, drv, snap, bossWas, os.clock())
end
task.spawn(function()
	waitReady()
	while alive do
		if Toggles.AutoDailies.Value and game.PlaceId == OVERWORLD_PLACE and not DD.active and os.clock() >= DD.nextCheck then
			local ok, err = xpcall(function()
				local g = bind()
				if not (g.N and g.Data) then return end
				local okf, saved = pcall(function() return isfile(dailyFile) and game:GetService("HttpService"):JSONDecode(readfile(dailyFile)) end)
				if okf and type(saved) == "table" and saved.id then -- a task was running when the place changed: carry on and restore afterwards
					local drv = dailyDriver(saved.id)
					if drv and os.time() - (saved.at or 0) < drv.seconds + 60 then
						log("INFO daily resume", saved.id)
						DD.changing = false
						dailyWatch(g, saved.id, drv, saved.snap or {}, saved.bossWas or Options.BossWorld.Value, os.clock() - (os.time() - saved.at))
						return
					end
					pcall(delfile, dailyFile)
				end
				dailyStep(g)
			end, debug.traceback)
			if not ok then
				log("ERROR dailies", err)
				if DD.active then DD.changing, DD.active = false, false questWant = nil end
				DD.nextCheck = os.clock() + 60
			end
		end
		task.wait(5)
	end
end)
end

local QUEST_WORLDS = { "alien", "pirate", "ninja", "city", "ant" }
local questSkip, questWatch, questLogged = {}, {}, {} -- questId -> os.clock() to skip until / { sum, since } / true once logged
local NO_FARM_EVENT = { weekly_challenge_win = true } -- farming never fills these, so they are skipped at once instead of after 6 min
local SUPPORTED_KILL = { kill = true, event = true, collect = true, stat = true } -- stat (e.g. total kills) fills up by farming -- collect = the item drops from kills of obj.from (water_shinobi 30%, pity after 4), so it is farmed like a kill
-- Accept was refused (res false) from another world on 2026-11-30 (pirate_captain / ninja_exile while standing in a different world) but worked from inside the giver's world,
-- so go to the giver's world first. Overworld_Travel is the same call the boss farm uses.
local function questGoWorld(g, world)
	if not world then return end
	local attr = require(game:GetService("ReplicatedStorage").Config.OverworldMode).CurrentWorldAttribute
	if LP:GetAttribute(attr) == world then return end
	local ok, err = pcall(g.N.Overworld_Travel.InvokeServer, g.N.Overworld_Travel, world)
	if not ok then log("ERROR quest travel", world, err) return end
	for _ = 1, 40 do
		task.wait(0.25)
		if LP:GetAttribute(attr) == world then break end
	end
	task.wait(1) -- the world's NPCs stream in
end
-- Equip objective (QuestObjectives.equip): met when the team holds a champion of obj.element (and shiny if obj.shiny), or when the quest already counted it once.
-- Network.SetEquippedChampions:FireServer(listOfUids) sets the whole team (ClientInventoryService). We put the wanted champion in the last slot, wait for the
-- objective to count, then send the original list back. Returns true/false, reason.
local function questEquip(g, RS, Q, QL, qid, idx, obj)
	if not (g.CD and g.N and g.N.SetEquippedChampions) then return false, "modules missing" end
	local champs, orig = g.Data:get("Champions") or {}, g.Data:get("EquippedChampions") or {}
	local pick
	for uid, c in champs do
		local okd, def = pcall(g.CD.get, c.id)
		if okd and def and (obj.element == nil or def.element == obj.element) and (not obj.shiny or c.shiny) and not table.find(orig, uid) then
			local t = table.clone(orig)
			t[math.max(#t, 1)] = uid
			if not (g.CR and g.CR.teamBlock(champs, t)) then pick = uid break end -- the game's own team rules
		end
	end
	if not pick then return false, "no such champion owned" end
	-- Checked live 2026-11-30: the server ignores a team change while the team is fighting; with Auto Farm off and RetreatUnits sent it took effect after ~7.5 s.
	-- The objective is met by the team itself (it is not counted in QuestProgress), so the quest is claimed WHILE the swapped-in champion is equipped.
	FS.pause() -- the farm must not move us during this
	g.N.RetreatUnits:FireServer()
	local team = table.clone(orig)
	team[math.max(#team, 1)] = pick
	local function equipped(list) local eq = g.Data:get("EquippedChampions") or {} return table.concat(eq, ",") == table.concat(list, ",") end
	local swapped = false
	for _ = 1, 16 do
		g.N.SetEquippedChampions:FireServer(team)
		task.wait(1.5)
		if equipped(team) then swapped = true break end
	end
	local claimed, why = false, "the team change was refused for 24 s"
	if swapped then
		why = "claim refused"
		for _ = 1, 20 do
			task.wait(0.25)
			local ctx = require(RS.Packages.Fusion).peek(require(RS.Client.services.ClientQuestContext))
			if QL.getQuestState(qid, ctx) == "claimable" then break end
		end
		local ok, res = pcall(g.N.ClaimQuest.InvokeServer, g.N.ClaimQuest, qid)
		claimed = ok and res == true
		if claimed then why = "claimed" end
	end
	for _ = 1, 20 do -- always put the original team back
		g.N.SetEquippedChampions:FireServer(orig)
		task.wait(1.5)
		if equipped(orig) then break end
	end
	if not equipped(orig) then log("ERROR quest equip: the original team could not be restored") end
	FS.pausedUntil = 0
	return claimed, why
end
-- Find objective: a Model tagged "QuestItem" with the item id in its attribute; its prompt calls Network.FindQuestItem:InvokeServer(questId) (tags/QuestItem.lua).
-- We stand next to the item that is still missing for this quest, then send the same call. Returns true/false, reason.
local function questFind(g, RS, Q, QL, qid, idx, obj)
	local ATTR = require(RS.Config.QuestItems).ID_ATTRIBUTE or "QuestItemId" -- checked live: the tagged models carry QuestItemId = "SnakeSeal" / "OldPact"
	local ctxm = require(RS.Packages.Fusion).peek(require(RS.Client.services.ClientQuestContext))
	local ids = obj.questItemIds or { obj.questItemId }
	local target
	for _, m in game:GetService("CollectionService"):GetTagged("QuestItem") do
		local id = m:GetAttribute(ATTR)
		if id and table.find(ids, id) and not QL.spotFound(qid, id, ctxm) then target = m break end
	end
	if not target then return false, "no item for this quest in the loaded world" end
	local pos = target:GetPivot().Position
	local root = hrp()
	if not root then return false, "no character" end
	-- the farm pulls the character to enemies, so it is switched off while we stand at the item ("Get closer to pick it up" came back when it was on; with it off
	-- the pickup worked 2 studs from the item, 2026-11-30). A single script teleport lands far short, so move in hops like the raid pad does.
	FS.pause() -- the farm must not move us during this
	local ok, res, reason
	for _ = 1, 3 do
		for _ = 1, 30 do
			local d = pos - root.Position
			if d.Magnitude <= 4 then break end
			QX.hop(root, root.Position + d.Unit * math.min(35, d.Magnitude - 2))
			task.wait(0.4)
			root = hrp() or root
		end
		task.wait(0.5) -- the prompt needs a moment to see us
		ok, res, reason = pcall(g.N.FindQuestItem.InvokeServer, g.N.FindQuestItem, qid)
		if not (ok and res == false and type(reason) == "table" and tostring(reason.template):find("closer")) then break end
	end
	FS.pausedUntil = 0
	task.wait(0.5)
	local found = ok and res ~= false and res ~= nil
	-- checked live 2026-11-30: the server answers false + { template = "Clear the {enemies} first" } while the item's guards are alive
	local guarded = ok and res == false and type(reason) == "table" and tostring(reason.template):find("^Clear") ~= nil
	return found, ("FindQuestItem -> " .. tostring(ok) .. " " .. tostring(res) .. " " .. (type(reason) == "table" and tostring(reason.template) or tostring(reason))), guarded and pos or nil
end
local questGuards, questGuardsSince = {}, {} -- questId -> position of the quest item whose guards are being cleared / when that started
local questCurrent -- the quest being handled; if its handler errors it is skipped for 10 min so the quests behind it still run
local questAutoAttack, questNeedAA = false, false -- the game's Auto Attack: is it on because of a quest / does the quest in hand need it
local function questAutoAttackOff()
	if not questAutoAttack then return end
	questAutoAttack = false
	local g = bind()
	if g.N and g.N.SetAutoAttack then g.N.SetAutoAttack:FireServer(false) log("INFO quest: the game's Auto Attack is off again") end
end
env.ACXQuestAAOff = questAutoAttackOff -- the quest toggles above this point are built earlier and could only see a nil global (bug found 2026-12-03)
-- Mission objective (UNVERIFIED live when written): the game's Go button warps to the giver (HubWarp.npc), then Lobby.OpenMission(missionId) = Lobby_SetChosenMission,
-- and the run starts with Lobby.SetReady(true, 1) like a raid. The mission is a fight in the instance place; winning it once meets the objective. The hub reloads in the
-- instance, so which mission is running is kept in a file; there Auto Farm fights, and on the result the chest is opened and "lobby" (Return) is voted.
local questMissionFile = ROOT .. "/quest_mission_" .. LP.UserId .. ".txt"
QX.missionFile = questMissionFile
-- Lost missions are remembered in a file (the hub reloads in every place, so an in-memory skip timer is gone by the time the overworld loads again; pirate_deeper_dig was
-- retried at once, twice, 2026-11-30). Two defeats of one mission within 30 minutes pause it for the rest of that half hour.
local questLossFile = ROOT .. "/quest_losses_" .. LP.UserId .. ".txt"
local function questLosses(id)
	local n = 0
	for line in (isfile(questLossFile) and readfile(questLossFile) or ""):gmatch("[^\n]+") do
		local mid, t = line:match("^(%S+) (%d+)$")
		if mid == id and os.time() - tonumber(t) < 1800 then n += 1 end
	end
	return n
end
local function questAddLoss(id)
	local keep = {}
	for line in (isfile(questLossFile) and readfile(questLossFile) or ""):gmatch("[^\n]+") do
		local _, t = line:match("^(%S+) (%d+)$")
		if t and os.time() - tonumber(t) < 1800 then keep[#keep + 1] = line end
	end
	keep[#keep + 1] = id .. " " .. os.time()
	pcall(writefile, questLossFile, table.concat(keep, "\n") .. "\n")
end
local function questMissionStart(g, RS, Q, QL, qid, obj, ctx)
	local Lobby = require(RS.Client.services.ClientLobbyService)
	if require(RS.Packages.Fusion).peek(Lobby.CurrentLobby) ~= nil then return false, "already in a room" end
	if questLosses(obj.missionId) >= 2 then return false, "lost twice in the last 30 minutes, waiting" end
	local m = require(RS.Config.Missions).get(obj.missionId)
	if not (m and QL.holdsMission(m.id, ctx)) then return false, "mission not offered yet" end
	questGoWorld(g, m.worldId)
	local npcId = Q.giverOf(qid)
	local wok, werr = xpcall(require(RS.Client.services.ClientHubWarpService).Warp, debug.traceback, require(RS.Shared.HubWarp).npc(npcId), function() end)
	if not wok then log("ERROR quest mission warp", werr) end
	task.wait(6)
	pcall(writefile, questMissionFile, obj.missionId .. " " .. os.time())
	Lobby.OpenMission(obj.missionId)
	task.wait(1.5)
	Lobby.SetReady(true, 1)
	task.wait(15) -- the teleport into the fight
	return true, "started " .. obj.missionId
end
local function questInstanceStep()
	local id, t = (isfile(questMissionFile) and readfile(questMissionFile) or ""):match("^(%S+) (%d+)$")
	if not id or os.time() - tonumber(t) > 7200 then return end
	FS.need()
	if not lastOutcome then
		-- An escort or defence the team cannot finish has no timer: GilbertXII sat 55 min in "The Dig" ("Get the Treasure Hunter to the X!", two units knocked out) and, with the old
		-- 30 min cut-off, then did nothing at all. After 10 min the run is given up like the game's Forfeit button does (ClientTeleportTransitionService.Depart kind "leave" sends
		-- MatchResults_LeaveRun, verified live 2026-12-02) and counts as a loss, so the 2-losses-in-30-min back-off applies.
		if os.time() - tonumber(t) > 600 then
			local RS = game:GetService("ReplicatedStorage")
			local g = bind()
			if require(RS.Packages.Fusion).peek(require(RS.Client.services.ClientMatchResultsService).CanLeaveMatch) then
				log("INFO quest mission", id, "not finished in 10 min, forfeiting")
				questAddLoss(id)
				pcall(writefile, questMissionFile, "")
				require(RS.Client.services.ClientTeleportTransitionService).Depart({ kind = "leave", send = function(tok) g.N.MatchResults_LeaveRun:FireServer(tok) end, onRefused = function() end })
			end
		end
		return
	end
	local outcome = lastOutcome
	lastOutcome = nil
	log("INFO quest mission result", id, outcome)
	if outcome ~= "victory" then questAddLoss(id) end
	local g = bind()
	task.wait(2)
	pcall(claimChests, g)
	pcall(writefile, questMissionFile, "")
	g.N.MatchResults_SetVote:FireServer("lobby", 1)
end
-- "Evolve a champion" (stat TotalEvolutions): evolves the champion that is cheapest to lose among those whose recipe (EvolveRules.recipeFor: items + gold) the account can pay.
-- The evolved unit keeps its level but loses its stars, so unequipped, non-shiny, unstarred, lowest level goes first. Returns ok, reason.
function QX.evolveOnce()
	if game.PlaceId ~= OVERWORLD_PLACE then return false, "not in the overworld" end
	local g = bind()
	if not (g.Data:get("Repaired") or {}).evolve_machine then return false, "the Evolution Machine is not repaired" end
	local ER = require(game:GetService("ReplicatedStorage").Shared.EvolveRules)
	local champs, items = g.Data:get("Champions") or {}, g.Data:get("Items") or {}
	local equipped = {}
	for _, u in g.Data:get("EquippedChampions") or {} do equipped[u] = true end
	local pick, pickScore, pickTo
	for uid, c in champs do
		local ok, r = pcall(ER.recipeFor, c.id)
		if ok and r then
			local can = true
			for _, req in r.requirements do if (items[req.item_id] or 0) < req.amount then can = false break end end
			if can then
				local score = (equipped[uid] and 1e6 or 0) + (c.shiny and 1e5 or 0) + (c.stars or 0) * 1e3 + g.LC.resolve(c).level
				if not pickScore or score < pickScore then pick, pickScore, pickTo = uid, score, r.to end
			end
		end
	end
	if not pick then return false, "no champion can evolve with the items owned" end
	-- the server answers { success = false, reason = "Can't evolve in combat" } (seen 2026-12-02): stop the farm and call the team back first, like the equip step, and retry
	FS.pause()
	g.N.RetreatUnits:FireServer()
	local ok, res, why, done
	for _ = 1, 10 do
		task.wait(1.5)
		ok, res = pcall(g.N.EvolveChampion.InvokeServer, g.N.EvolveChampion, pick)
		why = type(res) == "table" and tostring(res.reason or res.success) or tostring(res)
		done = ok and (res == true or (type(res) == "table" and res.success == true))
		if done or not tostring(why):find("combat") then break end
		g.N.RetreatUnits:FireServer()
	end
	FS.pausedUntil = 0
	return done, ("%s #%s -> %s: %s"):format(tostring(champs[pick].id), pick:sub(-4), pickTo, why)
end
-- "kill curse_king 3 times": a Boss-class enemy that is a world boss's featured enemy is only ever fought in that world's boss fight (Config/Bosses/<world>.featuredEnemyId).
function QX.bossWorldOf(g, RS, enemyId)
	if not QX.bossWorld then
		QX.bossWorld = {}
		for _, m in RS.Config.Bosses:GetChildren() do
			local ok, cfg = pcall(require, m)
			if ok and type(cfg) == "table" and cfg.featuredEnemyId then QX.bossWorld[cfg.featuredEnemyId] = m.Name end
		end
	end
	local ok, def = pcall(g.CD.get, enemyId) -- get() throws for an id the game does not know
	return ok and def and def.class == "Boss" and QX.bossWorld[enemyId] or nil
end
local function questStep(side, fromMain) -- side = true: Auto Side Quest (the lines that are not the world's main line); false: Auto Quest (main lines, then the boss; fromMain: it has run out and hands over to the side lines)
	if game.PlaceId == RAID_PLACE then
		-- A boss Auto Quest started: the saved toggles come back in file order, and restoring Auto Quest (after Auto Boss) switches Auto Boss off, so nothing ordered the team to
		-- attack and the fight timed out (found 2026-12-06, Ant King: 3 min, 0 targets). The boss marker says the boss is ours: turn Auto Boss back on, its loop fights and returns.
		if (questStartedBoss or questBossKill) and not Toggles.AutoBoss.Value then
			Toggles.AutoBoss:SetValue(true)
			log("INFO quest: Auto Boss was off in the boss fight, turned back on")
		end
		questInstanceStep()
		return
	end
	if game.PlaceId ~= OVERWORLD_PLACE then return end
	do -- a mission file still here 15 min after it was written is left over from a run that ended some other way (forfeit, disconnect): the next instance must not be mistaken for it
		local mid, mt = (isfile(questMissionFile) and readfile(questMissionFile) or ""):match("^(%S+) (%d+)$")
		if mid and os.time() - tonumber(mt) > 900 then pcall(writefile, questMissionFile, "") end
	end
	local g = bind()
	if not (g.N and g.Data) then return end
	questWant = nil -- set again below when the quest in hand needs a particular enemy
	local RS = game:GetService("ReplicatedStorage")
	local Q, QL = require(RS.Config.Quests), require(RS.Shared.QuestLogic)
	local ctx = require(RS.Packages.Fusion).peek(require(RS.Client.services.ClientQuestContext))
	local cleared, claimed = ctx.clearedBosses or {}, ctx.claimedQuestlines or {}
	local now = os.clock()
	local frontier
	for i, w in QUEST_WORLDS do
		if (i == 1 or cleared[QUEST_WORLDS[i - 1]]) and not cleared[w] then frontier = w break end
	end
	if not side and questStartedBoss and (not frontier or cleared[Options.BossWorld.Value]) then
		questStartedBoss = false
		QX.markBoss()
		if Toggles.AutoBoss.Value then Toggles.AutoBoss:SetValue(false) end
		log("INFO quest: boss cleared, moving on", tostring(Options.BossWorld.Value), "next", tostring(frontier))
	end
	-- Auto Quest owns Auto Boss while it is on (its tooltip says it turns Auto Boss off). A leftover Auto Boss on a boss that is already cleared (the quest-started flag lost to a place change,
	-- or an old save) would walk to a gate it cannot reach and hold the farm for good, so it is switched off here.
	if not side and not questStartedBoss and not questBossKill and Toggles.AutoBoss.Value and cleared[Options.BossWorld.Value] then
		Toggles.AutoBoss:SetValue(false)
		log("INFO quest: Auto Boss was left on for the cleared", tostring(Options.BossWorld.Value), "boss, switched off")
	end
	if questBossKill then -- repeating a world boss for a kill step: stop when the count is reached, the step is gone, or Auto Boss was switched off (a lost fight, or the owner)
		local k, sum = questBossKill, 0
		for _, n in (ctx.questProgress[k.qid] or {}).counts or {} do sum += n end
		if not Toggles.AutoBoss.Value or sum >= k.target or QL.getQuestState(k.qid, ctx) ~= "in_progress" then
			questBossKill = nil
			QX.markBoss()
			if Toggles.AutoBoss.Value then Toggles.AutoBoss:SetValue(false) end
			if sum < k.target then questSkip[k.qid] = now + 600 end
			log("INFO quest: boss kills stop", k.qid, sum .. "/" .. k.target)
		else
			setBit("raid", ("Quest: fighting the %s boss (%d / %d)"):format(k.world, sum, k.target))
			return
		end
	end
	if not side and questStartedBoss and Toggles.AutoBoss.Value then -- the boss farm is running: leave the character to it
		setBit("raid", "Quest: fighting the " .. tostring(Options.BossWorld.Value) .. " boss")
		return
	end
	-- which lines to work through: main = the non-postWorld lines of every open world, world order; side = every other line that is not a daily, ordered by the world its
	-- first quest belongs to (earlier world first; lines with no world first). A line whose quests are offered only later (opensAfter, world not open) is skipped by the offer check.
	local entries = {}
	if side then
		for id, line in Q.getAllLines() do
			if not line.daily and not (fromMain and line.weekly) then -- Auto Quest's hand-over skips the weeklies (endless grinds would hold the quest job for good)
				local lw = Q.worldOf(line.quests[1])
				local isMain = false
				if lw then for _, l in Q.worldLines(lw) do if l.id == id and not l.postWorld then isMain = true end end end
				-- weekly lines last: they have no world (so they sorted first) and some are endless ("defeat 100,000"), which kept the farm busy and the real quest lines never got their turn
				if not isMain then entries[#entries + 1] = { line = line, w = lw or QUEST_WORLDS[1], order = line.weekly and 99 or table.find(QUEST_WORLDS, lw or "") or 0 } end
			end
		end
		table.sort(entries, function(a, b) if a.order ~= b.order then return a.order < b.order end return a.line.id < b.line.id end)
	else
		for i, w in QUEST_WORLDS do
			if i > 1 and not cleared[QUEST_WORLDS[i - 1]] then break end -- world not open
			for _, line in Q.worldLines(w) do
				if not line.postWorld then entries[#entries + 1] = { line = line, w = w } end
			end
		end
	end
	for _, e in entries do
		local line, w = e.line, e.w
		do
			do
				local qid = line.quests[(claimed[line.id] or 0) + 1]
				questCurrent = qid
				if qid and (questSkip[qid] or 0) < now then
					local state = QL.getQuestState(qid, ctx)
					if state == "claimable" then
						local ok, res = pcall(g.N.ClaimQuest.InvokeServer, g.N.ClaimQuest, qid)
						if not (ok and res) then -- maybe the hand-in needs the giver's world: go there and try once more
							local NP = require(RS.Shared.NpcPhase)
							questGoWorld(g, NP.worldOf(QL.handInNpc(qid, ctx) or Q.giverOf(qid), ctx) or Q.worldOf(qid))
							ok, res = pcall(g.N.ClaimQuest.InvokeServer, g.N.ClaimQuest, qid)
						end
						log("INFO quest claim", qid, tostring(ok), tostring(res))
						if not (ok and res) then questSkip[qid] = now + 120 end
						setBit("raid", "Quest: claimed " .. qid)
						return
					elseif state == "locked" then
						local offer = QL.getOffer(qid, ctx)
						if offer and offer.available then
							questGoWorld(g, require(RS.Shared.NpcPhase).worldOf(offer.npcId, ctx) or Q.worldOf(qid))
							local ok, res = pcall(g.N.AcceptNpcQuest.InvokeServer, g.N.AcceptNpcQuest, offer.npcId, qid)
							log("INFO quest accept", qid, offer.npcId, tostring(ok), tostring(res))
							if not (ok and res) then questSkip[qid] = now + 120 end
							setBit("raid", "Quest: accepted " .. qid)
							return
						end
					elseif state == "in_progress" then
						local quest = Q.getQuest(qid)
						local objIdx, obj = QL.nextObjective(quest, QL.evaluateQuest(quest, ctx, ctx.questProgress[qid]))
						if obj and obj.kind == "boss" then
							-- handled below, after the quests that can run now
						elseif obj and obj.kind == "mission" then
							local okp, ok, why = pcall(questMissionStart, g, RS, Q, QL, qid, obj, ctx) -- an error here must not block the quests behind this one
							if not okp then log("ERROR quest mission", qid, tostring(ok)) ok, why = false, "error" end
							log("INFO quest mission", qid, tostring(obj.missionId), tostring(ok), tostring(why))
							if not ok then questSkip[qid] = now + 600 end
							setBit("raid", "Quest: mission " .. tostring(obj.missionId))
							return
						elseif obj and obj.kind == "repair" then
							-- UNVERIFIED live (no open quest needed it): Repairs.get(id) = { price, place = { worldId } }, paid in gold (Repairs.currencyOf), RepairObject:InvokeServer(id)
							local Repairs = require(RS.Config.Repairs)
							local def = Repairs.get(obj.repairId)
							local gold = (g.Data:get("Items") or {}).gold or 0
							if not def or Repairs.currencyOf(def) ~= "gold" then
								questSkip[qid] = now + 600
								log("INFO quest repair needs something other than gold, skipping", qid, obj.repairId)
							elseif gold >= (def.price or 0) then
								questGoWorld(g, def.place and def.place.worldId or w)
								local ok, res = pcall(g.N.RepairObject.InvokeServer, g.N.RepairObject, obj.repairId)
								log("INFO quest repair", obj.repairId, tostring(def.price), tostring(ok), tostring(res))
								if not (ok and res) then questSkip[qid] = now + 300 end
								setBit("raid", "Quest: repaired " .. obj.repairId)
								return
							else
								FS.need()
								setBit("raid", ("Quest: farming gold for %s (%s / %s)"):format(obj.repairId, commas(gold), commas(def.price or 0)))
								return
							end
						elseif obj and obj.kind == "meet" then
							-- UNVERIFIED live: the game's talk calls Network.MeetNpc:FireServer(npcId) (ClientNpcService)
							questGoWorld(g, require(RS.Shared.NpcPhase).worldOf(obj.npcId, ctx) or w)
							g.N.MeetNpc:FireServer(obj.npcId)
							log("INFO quest meet", qid, obj.npcId)
							questSkip[qid] = now + 30
							setBit("raid", "Quest: meeting " .. tostring(obj.npcId))
							return
						elseif obj and obj.kind == "event" and obj.event == "champion_fed" then
							local ok, why = questFeedOnce()
							log("INFO quest feed", qid, tostring(ok), tostring(why))
							questSkip[qid] = now + (ok and 15 or 120)
							setBit("raid", "Quest: feeding a champion")
							return
						elseif obj and obj.kind == "find" then
							local where = Q.worldOf(qid) or w
							questGoWorld(g, where)
							if questGuards[qid] then
								-- the item's guards are being fought: stay with the farm, aimed at the packs around the item, until none is left, then try the pickup again
								questWant = { near = questGuards[qid], radius = 90 }
								FS.need()
								if questWantMatched and now - (questGuardsSince[qid] or now) < 300 then
									setBit("raid", "Quest: clearing the guards of " .. qid)
									return
								end
							end
							local ok, why, guardPos = questFind(g, RS, Q, QL, qid, objIdx, obj)
							log("INFO quest find", qid, tostring(ok), tostring(why))
							if guardPos then
								if not questGuards[qid] then questGuardsSince[qid] = now end
								questGuards[qid] = guardPos
								questWant = { near = guardPos, radius = 90 }
								FS.need()
								setBit("raid", "Quest: clearing the guards of " .. qid)
								return
							end
							questGuards[qid] = nil
							if not ok then questSkip[qid] = now + 30 end
							setBit("raid", "Quest: find step " .. qid)
							return
						elseif obj and obj.kind == "equip" then
							-- "Equip a Fire champion": the team is swapped for a moment, the quest counts it once, then the original team is put back (teams stay as the owner set them)
							local ok, why = questEquip(g, RS, Q, QL, qid, objIdx, obj)
							log("INFO quest equip", qid, tostring(obj.element), tostring(ok), tostring(why))
							if not ok then questSkip[qid] = now + 600 end
							setBit("raid", "Quest: equip step " .. qid)
							return
						elseif obj and obj.kind == "stat" and obj.stat == "TotalEvolutions" then
							local ok, why = QX.evolveOnce()
							log("INFO quest evolve", qid, tostring(ok), tostring(why))
							questSkip[qid] = now + (ok and 15 or 600)
							setBit("raid", "Quest: evolving a champion")
							return
						elseif obj and obj.kind == "flag" then
							-- "Break the Veil Vessel": the flag is granted by beating a camp (OverworldMode.getFlagCamp(flagId) = world, campId). The camp's marker is tagged
							-- OverworldCampMarker with CampId; the farm is aimed at the packs around it, like the guards of a quest item.
							local OM = require(RS.Config.OverworldMode)
							local campWorld, campId = OM.getFlagCamp(obj.flagId)
							QX.flagSince[qid] = QX.flagSince[qid] or now
							if not campWorld then
								log("INFO quest flag has no camp, skipping", qid, tostring(obj.flagId))
								questSkip[qid] = now + 1800
							elseif now - QX.flagSince[qid] > 420 then
								log("INFO quest flag camp not beaten in 7 min, skipping", qid, tostring(campId))
								questSkip[qid], QX.flagSince[qid] = now + 1800, nil
							else
								questGoWorld(g, campWorld)
								local marker
								for _, inst in game:GetService("CollectionService"):GetTagged(OM.CampMarkerTag) do
									if inst:GetAttribute(OM.CampIdAttribute) == campId then marker = inst break end
								end
								if marker then
									questWant = { near = marker:IsA("BasePart") and marker.Position or marker:GetPivot().Position, radius = 60 }
									FS.need()
									setBit("raid", ("Quest: breaking the %s camp%s"):format(tostring(campId), marker:GetAttribute(OM.CampStandingAttribute) and "" or " (waiting for it to respawn)"))
								else
									setBit("raid", "Quest: looking for the " .. tostring(campId) .. " camp")
								end
								return
							end
						elseif obj and obj.kind == "kill" and obj.enemyId and Toggles.QuestBosses.Value and QX.bossWorldOf(g, RS, obj.enemyId) then
							local bw = QX.bossWorldOf(g, RS, obj.enemyId)
							local def = require(RS.Config.Repairs).forBossGate(bw)
							if not cleared[bw] or (def and not require(RS.Shared.RepairRules).isRepaired(g.Data:get("Repaired"), def.id)) then
								log("INFO quest boss kill needs the", bw, "boss cleared and its portal repaired, skipping", qid)
								questSkip[qid] = now + 600
							elseif bossRetryAt > now then
								questSkip[qid] = bossRetryAt
							else
								Options.BossWorld:SetValue(bw)
								Toggles.AutoBoss:SetValue(true)
								questBossKill = { qid = qid, world = bw, target = obj.target or 1 }
								QX.markBoss("kill", qid, bw, obj.target or 1)
								log("INFO quest: fighting the", bw, "boss for", qid)
								setBit("raid", "Quest: fighting the " .. bw .. " boss")
								return
							end
						elseif obj and SUPPORTED_KILL[obj.kind] and not (obj.kind == "event" and NO_FARM_EVENT[obj.event]) then
							local sum = 0
							for _, n in (ctx.questProgress[qid] or {}).counts or {} do sum += n end
							local watch = questWatch[qid]
							if not watch or watch.sum ~= sum then questWatch[qid] = { sum = sum, since = now }
							elseif now - watch.since > 360 then
								log("INFO quest no progress for 6 min, skipping", qid, obj.kind, tostring(obj.event or obj.enemyId or obj.enemyElement))
								questSkip[qid], questWatch[qid] = now + 1800, nil
								return
							end
							local want = (obj.kind == "kill" and (obj.enemyId and { enemyId = obj.enemyId } or (obj.enemyElement and { element = obj.enemyElement })))
								or (obj.kind == "collect" and obj.from and { enemyId = obj.from }) or nil
							questWant = want or nil
							-- "kill N enemies with Auto Attack" (daireb_quests_2): the kills only count while the game's own Auto Attack is on (Network.SetAutoAttack:FireServer(true),
							-- verified 2026-11-30: 0 -> 9 in 25 s). It is switched off again as soon as no quest needs it.
							if obj.kind == "event" and obj.event == "auto_attack_kill" then
								questNeedAA = true
								if not questAutoAttack then
									g.N.SetAutoAttack:FireServer(true)
									questAutoAttack = true
									log("INFO quest: the game's Auto Attack is on for", qid)
								end
							end
							local where = obj.enemyWorld or Q.worldOf(qid) or w
							local attr = require(RS.Config.OverworldMode).CurrentWorldAttribute
							if LP:GetAttribute(attr) ~= where then
								local ok, err = pcall(g.N.Overworld_Travel.InvokeServer, g.N.Overworld_Travel, where)
								if not ok then log("ERROR quest travel", where, err) end
								task.wait(5)
							end
							FS.need()
							setBit("raid", ("Quest: %s (%s %s)"):format(qid, obj.kind, tostring(obj.event or obj.enemyId or obj.enemyElement or "")))
							return
						elseif obj and not questLogged[qid] then
							questLogged[qid] = true
							log("INFO quest needs a step that is not automated, skipping", qid, obj.kind)
							questSkip[qid] = now + 600
						else
							questSkip[qid] = now + 600
						end
					end
				end
			end
		end
	end
	if side then
		if fromMain then QX.idle.quest = os.clock() + 300 end
		setBit("raid", "Side quests: nothing left that can run now")
		return
	end
	if frontier and not Toggles.QuestBosses.Value then
		QX.idle.quest = os.clock() + 300 -- Auto Priority moves on to the next job and tries the quests again in 5 min
		setBit("raid", ("Quest: nothing left to farm here. The %s boss opens the next world (turn on Fight world bosses)"):format(frontier))
	elseif frontier then -- no quest left that can run: the frontier world's boss opens the next world
		-- The boss gate must be repaired first (Config/Repairs: alien 1,000, pirate 4,000, ninja 300,000, city 3,000,000, ant 12,000,000 gold; Repairs.forBossGate(world),
		-- RepairRules.isRepaired(data.Repaired, id), Network.RepairObject:InvokeServer(id)). That spends gold, so it only happens when "Pay for boss portals" is on.
		if bossRetryAt > now then -- lost the boss twice: farm (kills give xp and gold) until the retry time; Auto Feed levels the units picked on the Units tab
			FS.need()
			questGoWorld(g, frontier)
			-- fruit to the hard cap on the team (owner's pick, 2026-11-30); one feed per step, cheapest fruit first, never more than the game says is needed
			local fed = feedStep(g.Data:get("EquippedChampions") or {}, true)
			local starred = not fed and starUpStep(starUpTargets(false)) -- team stars from duplicates (owner's pick, 2026-11-30)
			setBit("raid", ("Quest: leveling up (%s), %s boss retry in %d min"):format(fed and "feeding fruit" or (starred and "star-up" or "farming"), frontier, math.ceil((bossRetryAt - now) / 60)))
			return
		end
		local Repairs = require(RS.Config.Repairs)
		local def = Repairs.forBossGate(frontier)
		if def and not require(RS.Shared.RepairRules).isRepaired(g.Data:get("Repaired"), def.id) then
			local gold = (g.Data:get("Items") or {}).gold or 0
			if Toggles.QuestPayPortals.Value and gold < def.price then -- fallback: farm until the portal is affordable (Auto Collect keeps the gold drops)
				FS.need()
				questGoWorld(g, frontier)
				setBit("raid", ("Quest: farming gold for the %s portal (%s / %s)"):format(frontier, commas(gold), commas(def.price)))
				return
			end
			if Toggles.QuestPayPortals.Value and gold >= def.price and (questSkip[def.id] or 0) < now then
				questGoWorld(g, def.place and def.place.worldId or frontier)
				local ok, res = pcall(g.N.RepairObject.InvokeServer, g.N.RepairObject, def.id)
				log("INFO quest repair", def.id, def.price, tostring(ok), tostring(res))
				if not (ok and res) then questSkip[def.id] = now + 300 end
				setBit("raid", "Quest: repaired " .. def.id)
				return
			end
			setBit("raid", ("Quest: the %s boss portal costs %s gold%s"):format(frontier, commas(def.price),
				Toggles.QuestPayPortals.Value and (gold < def.price and " (not enough gold)" or "") or " - turn on Pay for boss portals"))
			return
		end
		if not Toggles.AutoBoss.Value then
			Options.BossWorld:SetValue(frontier)
			questStartedBoss = true
			QX.markBoss("frontier", "-", frontier, 0)
			Toggles.AutoBoss:SetValue(true)
			log("INFO quest: starting the boss of", frontier)
		end
		setBit("raid", "Quest: boss of " .. frontier)
	else -- every world is cleared and its main lines are done: carry on with the other lines (Solo Hunter's rifts ...), as Auto Side Quest would
		return questStep(true, true)
	end
end
task.spawn(function()
	waitReady()
	while alive do
		if Toggles.AutoQuest.Value or Toggles.AutoSideQuest.Value then
			questCurrent = nil
			questNeedAA = false
			local ok, err = xpcall(questStep, debug.traceback, Toggles.AutoSideQuest.Value)
			if game.PlaceId == OVERWORLD_PLACE and not questNeedAA then questAutoAttackOff() end
			if not ok then
				log("ERROR quest", questCurrent, err)
				if questCurrent then questSkip[questCurrent] = os.clock() + 600 end
				task.wait(2)
			end
		end
		task.wait(3)
	end
end)

-- ===== PRIORITY =====
-- One scheduler instead of Auto Raid / Auto Boss / Auto Quest / Auto Farm fighting over the character (modelled on BigFroot's Priority tab, owner 2026-12-02): the first job in the
-- list that is switched on and has work runs; the others are switched off. A fight, raid or mission in progress is never interrupted. It only flips the same toggles the player
-- would, so every job keeps its own loop. A job with nothing to do (QX.idle[job] = os.clock() until which it rests) is skipped: Quest reports that, Boss rests while its gate is blocked.
QX.idle = {}
QX.JOBS = { raid = "Raid", boss = "Boss", quest = "Quest", farm = "Farm", smart = "Smart Farm", tower = "Tower" }
QX.JOBTOGGLE = { raid = "AutoRaid", boss = "AutoBoss", quest = "AutoQuest", farm = "AutoFarm", smart = "SmartFarm", tower = "AutoTower" }
do -- own scope: the main chunk is at Luau's 200-local limit
local pr = Tabs.Priority:AddLeftGroupbox("Auto Priority", "list-ordered")
pr:AddToggle("AutoPriority", { Text = "Auto Priority", Default = false, Tooltip = "Runs the first job below that is on and has work. A fight, raid or mission in progress finishes first. While it is on it switches Auto Raid, Auto Boss, Auto Quest and Auto Farm for you." })
Toggles.AutoPriority:OnChanged(function() -- back to plain Party Farm: Auto Raid is switched on with it
	if not Toggles.AutoPriority.Value and Toggles.PartyFarm and Toggles.PartyFarm.Value and not Toggles.AutoRaid.Value then Toggles.AutoRaid:SetValue(true) end
end)
local prOrderLabel = pr:AddLabel("", true)
pr:AddDropdown("PrioPick", { Text = "Job", Values = { "Quest", "Boss", "Raid", "Farm", "Smart Farm", "Tower" }, Default = 1 })
pr:AddButton("Move up", function() QX.prioMove(-1) end)
pr:AddButton("Move down", function() QX.prioMove(1) end)
pr:AddDropdown("PrioOn", { Text = "Jobs on", Values = { "Quest", "Boss", "Raid", "Farm", "Smart Farm", "Tower" }, Multi = true, Default = { "Quest", "Raid", "Farm" } })
pr:AddInput("PrioOrder", { Text = "Order", Default = "quest,boss,raid,farm" })
pcall(Options.PrioOrder.SetVisible, Options.PrioOrder, false) -- only here so the order is saved with the config
local prStatus = pr:AddLabel("Now: off", true)
function QX.prioOrder() -- the saved order, repaired: unknown keys dropped, missing jobs appended
	local out, seen = {}, {}
	for k in tostring(Options.PrioOrder.Value):gmatch("[^,]+") do
		if QX.JOBS[k] and not seen[k] then seen[k] = true out[#out + 1] = k end
	end
	for _, k in { "quest", "boss", "raid", "farm", "smart", "tower" } do if not seen[k] then out[#out + 1] = k end end
	return out
end
function QX.prioLabel()
	local parts = {}
	for i, k in QX.prioOrder() do parts[#parts + 1] = ("%d %s%s"):format(i, QX.JOBS[k], Options.PrioOn.Value[QX.JOBS[k]] and "" or " (off)") end
	prOrderLabel:SetText(table.concat(parts, "  >  "))
end
function QX.prioMove(dir)
	local order, pick = QX.prioOrder(), nil
	for k, label in QX.JOBS do if label == Options.PrioPick.Value then pick = k end end
	local i = pick and table.find(order, pick)
	if not i or not order[i + dir] then return end
	order[i], order[i + dir] = order[i + dir], order[i]
	Options.PrioOrder:SetValue(table.concat(order, ","))
	QX.prioLabel()
end
Options.PrioOn:OnChanged(QX.prioLabel)
Options.PrioOrder:OnChanged(QX.prioLabel)
QX.prioLabel()
function QX.prioStep()
	local now = os.clock()
	-- hold: something is mid-way and switching its toggle off would strand it (a mission run in the instance place needs the quest hub on, the equip/evolve/pickup steps pause the farm)
	local mission = isfile(QX.missionFile) and readfile(QX.missionFile) or ""
	do -- a mission file older than 15 min is left over (a run that ended another way); Auto Quest clears it only while it runs, so with Auto Quest off it held the list for good (2026-12-07: 15/15 raid wins, nothing joined)
		local mid, mt = mission:match("^(%S+) (%d+)$")
		if mid and os.time() - tonumber(mt) > 900 then pcall(writefile, QX.missionFile, "") mission = "" log("INFO priority: cleared a stale mission file", mid) end
	end
	if game.PlaceId ~= OVERWORLD_PLACE or raidBusy or QX.DD.active or QX.DD.changing or now < FS.pausedUntil or mission ~= "" then
		prStatus:SetText("Now: finishing what is running")
		-- a job that is still "mid-way" in the overworld after 12 min is stuck (GilbertXII sat in "Raid: starting" with the lobby open): rest it for 15 min so the list moves on
		if game.PlaceId ~= OVERWORLD_PLACE then QX.holdSince = nil return end
		QX.holdSince = QX.holdSince or now
		if QX.DD.active or QX.DD.changing then QX.holdSince = nil end -- Auto Dailies has its own timeouts
		if QX.holdSince and now - QX.holdSince > 720 then
			QX.holdSince = nil
			for k, tn in QX.JOBTOGGLE do
				if Toggles[tn].Value then
					QX.idle[k] = now + 900
					Toggles[tn]:SetValue(false)
					log("INFO priority:", k, "has been busy for 12 min in the overworld, resting it for 15 min")
				end
			end
			raidBusy = false
			FS.pausedUntil = 0
		end
		return
	end
	QX.holdSince = nil
	local pick
	local follow, hostJob = QX.partyFollow()
	if follow then -- a party member does what the host's list picked
		if not (hostJob and QX.JOBS[hostJob]) then prStatus:SetText("Now: waiting for the host's job") return end
		pick = hostJob
	end
	for _, k in follow and {} or QX.prioOrder() do
		local idle = QX.idle[k] or 0
		if k == "boss" then idle = math.max(idle, bossBlockedUntil) end
		if k == "raid" then -- the 15 wins/hour cap (RaidRun.allowanceWait): while it is spent the raid job rests and the next job on the list runs
			local okW, w = pcall(function() return require(game:GetService("ReplicatedStorage").Config.RaidRun).allowanceWait(bind().Data:get("RaidAllowance"), os.time()) end)
			if Toggles.PartyFarm.Value then okW, w = true, QX.partyCapWait() end -- a party raid needs a win left on every account
			if okW and w > 0 then
				idle = math.max(idle, now + w)
				if not QX.capPrio then QX.capPrio = true log("INFO priority: raid cap reached, other jobs run for", w, "s") end
			else QX.capPrio = nil end
		end
		if k == "tower" then idle = math.max(idle, now + (QX.towerState() - os.time())) end -- resting after 3 failed floors (Auto Tower)
		if Options.PrioOn.Value[QX.JOBS[k]] and idle < now then pick = k break end
	end
	QX.partyPick = pick -- the host's file carries it (P.write)
	if not pick then prStatus:SetText("Now: nothing to do") return end
	for k, tn in QX.JOBTOGGLE do
		if k ~= pick and Toggles[tn].Value then Toggles[tn]:SetValue(false) end
	end
	if Toggles.AutoSideQuest.Value then Toggles.AutoSideQuest:SetValue(false) end
	if pick ~= "raid" then -- a raid room that was open when the job changed (the party room, a solo one) would block the farm: leave it
		local okL, Lobby = pcall(require, game:GetService("ReplicatedStorage").Client.services.ClientLobbyService)
		local room = okL and require(game:GetService("ReplicatedStorage").Packages.Fusion).peek(Lobby.CurrentLobby)
		if room and room.state == "selecting" then
			log("INFO priority: leaving the raid room, the job is", pick)
			pcall(Lobby.Leave)
		end
	end
	local t = Toggles[QX.JOBTOGGLE[pick]]
	if not t.Value then
		t:SetValue(true)
		log("INFO priority: running", pick)
	end
	prStatus:SetText("Now: " .. QX.JOBS[pick])
end
task.spawn(function()
	waitReady()
	while alive do
		if Toggles.AutoPriority.Value then
			local ok, err = xpcall(QX.prioStep, debug.traceback)
			if not ok then log("ERROR priority", err) task.wait(3) end
		end
		task.wait(4)
	end
end)
end
-- ===== TEAMS =====
-- One team per situation (every farm map, every boss, every raid, a raid that bans a class); the hub equips it by itself when that situation starts.
-- Facts (docs/game-rules.md): SetEquippedChampions(list of uids) is refused while the team is fighting and works after RetreatUnits + a few seconds, so teams are only
-- swapped between fights (when a job starts, or the map changes), never mid-fight. ChampionRules.teamBlock is the game's own legality check.
-- The saved team presets in the game's code (Config.TeamPresets) are dev fixtures, not a player feature, so they are not used.
do
local HS = game:GetService("HttpService")
local teamsFile = ROOT .. "/teams_" .. LP.UserId .. ".json"
local teams = {} -- scenario key -> { uid, ... }; kept in its own file because the pickers only show the scenario being edited
do local okT, d = pcall(function() return HS:JSONDecode(readfile(teamsFile)) end) if okT and type(d) == "table" then teams = d end end
local function saveTeams() local okS, e = pcall(writefile, teamsFile, HS:JSONEncode(teams)) if not okS then log("ERROR teams save", tostring(e)) end end

local keyLabel = {} -- key -> "Farm: Blue Planet" (status line)
local modeMaps, mapKey = { Farm = {}, Boss = {}, Raid = {}, Tower = {}, Summon = {} }, { Farm = {}, Boss = {}, Raid = {}, Tower = {}, Summon = {} } -- two short dropdowns (mode, then map) instead of one long list
local function addKey(k, mode, l) local list = modeMaps[mode] list[#list + 1] = l mapKey[mode][l] = k keyLabel[k] = mode .. ": " .. l end
local worlds = { "alien", "pirate", "ninja", "city", "ant" }
addKey("farm", "Farm", "Any map")
for _, w in worlds do addKey("farm:" .. w, "Farm", QX.WL[w]) end
addKey("boss", "Boss", "Any map")
for _, w in worlds do addKey("boss:" .. w, "Boss", QX.WL[w]) end
addKey("raid", "Raid", "Any raid")
for _, name in RAID_NAMES do addKey("raid:" .. RAID_ID[name], "Raid", name) end
addKey("raid_ban", "Raid", "A class is banned")
addKey("tower", "Tower", "Any tower")
addKey("tower:infinite", "Tower", "Infinite Tower")
addKey("tower:elemental", "Tower", "Elemental Tower")
addKey("summon", "Summon", "Summon banner")
keyLabel.previous = "Previous team" -- not a setting: the team that was on before Auto Summon, put back when it ends

local function owned(uids)
	local g = bind()
	local champs = g.Data and g.Data:get("Champions") or {}
	local out = {}
	for _, uid in uids or {} do if champs[uid] then out[#out + 1] = uid end end
	return out, champs, g
end
local function sameSet(a, b)
	if #a ~= #b then return false end
	local t = table.clone(a) table.sort(t)
	local u = table.clone(b) table.sort(u)
	return table.concat(t, ",") == table.concat(u, ",")
end

-- Equips the team for `key` (falls back to the "any" entry). Returns true when that team is on, false when it could not be, nil when there is nothing to do.
QX.teamFail = {}
local function equip(key, want)
	local team, champs, g = owned(want)
	if #team == 0 or not (g.N and g.N.SetEquippedChampions) then return nil end
	local eq = g.Data:get("EquippedChampions") or {}
	if sameSet(team, eq) then return true end
	local sig = key .. ":" .. table.concat(team, ",")
	if (QX.teamFail[sig] or 0) > os.clock() then return false end
	if g.CR then
		local why = g.CR.teamBlock(champs, team) -- the game's own team rules
		if why then
			QX.teamFail[sig] = os.clock() + 300
			log("ERROR teams: the game does not allow the team for", key, tostring(why))
			return false
		end
	end
	FS.pause(60) -- the farm must not move us during this
	g.N.RetreatUnits:FireServer()
	local done = false
	for _ = 1, 16 do
		g.N.SetEquippedChampions:FireServer(team)
		task.wait(1.5)
		if sameSet(team, g.Data:get("EquippedChampions") or {}) then done = true break end
	end
	FS.pausedUntil = 0
	if done then
		log("INFO teams: equipped the team for", key, #team, "champions")
		setBit("teams", "Team: " .. (keyLabel[key] or key))
		return true
	end
	QX.teamFail[sig] = os.clock() + 120
	log("ERROR teams: the team change for", key, "was refused for 24 s")
	return false
end
function QX.applyTeam(key)
	if not (Toggles.TeamsOn and Toggles.TeamsOn.Value) then return nil end
	local want = teams[key] or teams[key:match("^(%a+):")]
	if not want or #want == 0 then return nil end
	return equip(key, want)
end

-- which situation the hub is in right now (overworld only; raids set their own team before the room is made)
local function scenario()
	if game.PlaceId ~= OVERWORLD_PLACE or raidBusy then return nil end
	if os.clock() < FS.pausedUntil then return nil end
	if Toggles.AutoSummon.Value then return "summon" end -- Auto Summon owns the team while it runs (the loop below puts the old team back when it ends)
	if Toggles.AutoRaid.Value then return nil end
	if Toggles.AutoBoss.Value then return "boss:" .. tostring(Options.BossWorld.Value) end
	if Toggles.AutoFarm.Value or Toggles.SmartFarm.Value then
		local w = LP:GetAttribute(require(game:GetService("ReplicatedStorage").Config.OverworldMode).CurrentWorldAttribute)
		return w and ("farm:" .. w) or "farm"
	end
	return nil
end

local tm = Tabs.Teams:AddLeftGroupbox("Auto Teams", "users")
tm:AddToggle("TeamsOn", { Text = "Auto Teams", Default = false })
local mapIcons = { ["Marines"] = QX.WI.pirate, ["Curse City"] = QX.WI.city } -- tiles instead of a pop-up list: a list opened near the bottom ran past the window and could not be clicked (owner 2026-12-04)
for _, w in worlds do mapIcons[QX.WL[w]] = QX.WI[w] end
mapIcons["A class is banned"] = "rbxassetid://72385716590284" -- the game's Vanguard class icon (Theme.Asset.class_icon.Vanguard), crossed out by the tile
tm:AddDropdown("TeamMode", { Text = "Mode", Values = { "Farm", "Boss", "Raid", "Tower", "Summon" }, Default = 1 })
tm:AddDropdown("TeamMap", { Text = "Map", Values = modeMaps.Farm, Default = 1, Icons = NATIVE and mapIcons or nil, Crossed = { ["A class is banned"] = true } })
local TeamStatus = tm:AddLabel("Team: not changed yet", true)
local slotMax = 5
pcall(function() slotMax = require(game:GetService("ReplicatedStorage").Config.EquipSlotsConfig).MAX_SLOTS end)
local loading = false
local function collect()
	local list = {}
	for i = 1, slotMax do local v = Options["TeamSlot" .. i].Value if type(v) == "string" and v ~= "" then list[#list + 1] = v end end
	return list
end
local function curKey() local m = Options.TeamMode.Value return m and mapKey[m] and mapKey[m][Options.TeamMap.Value] or (m and m:lower()) or "farm" end
if tm.AddTeamRow then -- all slots side by side in one row; a champion another slot already holds cannot be picked again
	tm:AddTeamRow("TeamSlot", { Slots = slotMax, Subtitle = "Select a champion for this team",
		Taken = function(idx)
			local t = {}
			for i = 1, slotMax do local n = "TeamSlot" .. i local v = n ~= idx and Options[n].Value if type(v) == "string" and v ~= "" then t[v] = true end end
			return t
		end,
		GetChampion = function(uid) local g = bind() return g.Data and (g.Data:get("Champions") or {})[uid] end,
		Describe = function(uid)
			local g = bind()
			local c = g.Data and (g.Data:get("Champions") or {})[uid]
			if not c then return nil end
			local okd, d = pcall(g.CD.get, c.id)
			return ("%s%s"):format(okd and d and d.displayName or c.id, (c.stars or 0) > 0 and (" (%d Stars)"):format(c.stars) or "")
		end })
	for i = 1, slotMax do
		Options["TeamSlot" .. i]:OnChanged(function()
			if loading then return end
			teams[curKey()] = collect()
			saveTeams()
		end)
	end
else
	tm:AddLabel("Teams need the native window (champion cards).", true)
end
local function showTeam()
	loading = true
	local t = teams[curKey()] or {}
	for i = 1, slotMax do
		local o = Options["TeamSlot" .. i]
		if o then pcall(o.SetValue, o, t[i]) end
	end
	loading = false
end
Options.TeamMode:OnChanged(function() -- the map list follows the mode
	local list = modeMaps[Options.TeamMode.Value] or modeMaps.Farm
	Options.TeamMap:SetValues(list)
	Options.TeamMap:SetValue(list[1])
	showTeam()
end)
Options.TeamMap:OnChanged(showTeam)
tm:AddButton("Use my equipped team here", function()
	local g = bind()
	local eq = g.Data and g.Data:get("EquippedChampions") or {}
	teams[curKey()] = table.clone(eq)
	saveTeams()
	showTeam()
end)
tm:AddButton("Clear this situation", function() teams[curKey()] = nil saveTeams() showTeam() end)
showTeam()

local lastKey
local prevTeam -- the team that was on when Auto Summon took over; nil when nothing was swapped for it
task.spawn(function()
	waitReady()
	while alive do
		local okW, errW = xpcall(function()
			local key = Toggles.TeamsOn.Value and scenario()
			if prevTeam and not (Toggles.TeamsOn.Value and Toggles.AutoSummon.Value) and game.PlaceId == OVERWORLD_PLACE and not raidBusy then
				-- Auto Summon ended: the team of whatever runs next, else the team that was on before
				local pt = prevTeam
				prevTeam, lastKey = nil, nil
				local res = key and QX.applyTeam(key)
				if res == nil then equip("previous", pt) end
				if res ~= false then lastKey = key end
				QX.summonHoldUntil = 0 -- the old team is back: the farm may go on
			elseif key == "summon" and key ~= lastKey then
				local before = prevTeam or table.clone((bind().Data and bind().Data:get("EquippedChampions")) or {})
				local res = QX.applyTeam(key)
				if res ~= nil then prevTeam = before end -- only remembered when a summon team is set
				if res ~= false then lastKey = key end
			elseif key and key ~= lastKey then
				local res = QX.applyTeam(key)
				if res ~= false then lastKey = key end -- a refused change is tried again only after its back-off
			elseif not key then lastKey = lastKey end
			if not prevTeam and not Toggles.AutoSummon.Value then QX.summonHoldUntil = 0 end -- nothing was swapped for the summon: nothing to wait for
			local eq = (bind().Data and bind().Data:get("EquippedChampions")) or {}
			QX.setLabel(TeamStatus, ("Team: %d equipped. Now: %s"):format(#eq, key and (keyLabel[key] or keyLabel[key:match("^(%a+):")] or key) or "nothing to switch for"))
		end, debug.traceback)
		if not okW then log("ERROR teams loop", errW) task.wait(5) end
		task.wait(4)
	end
end)
end
task.spawn(function()
	waitReady()
	while alive do
		local ok, err = xpcall(QX.refreshCards, debug.traceback)
		if not ok then log("ERROR card status", err) task.wait(5) end
		if os.clock() - (QX.enemiesAt or 0) > 15 then
			QX.enemiesAt = os.clock()
			local oke, erre = xpcall(QX.refreshEnemies, debug.traceback)
			if not oke then log("ERROR enemies list", erre) end
		end
		task.wait(1)
	end
end)

-- ===== AUTO UNLOCK BANNERS =====
-- Unlocks every world's summon banner that can be unlocked (free: the game's own prompt says "It's free!"). Rule (BannerRules.canUnlock, 2026-11-30): the banner is
-- not unlocked yet and its world is open (the previous boss is cleared). Call: Network.UnlockBanner:InvokeServer(bannerId), bannerId = the world id
-- ("pirate", "ninja", ...) from the stand's BannerId attribute (SummonStand.bannerIdOf). We stand next to the stand first, like the player does.
-- Runs only while Auto Raid and Auto Boss are off, because all three move the character.
sm:AddToggle("AutoUnlockBanners", { Text = "Auto Unlock Banners", Default = true })
local BANNER_WORLDS = { "alien", "pirate", "ninja", "city", "ant" }
local bannerBlockedUntil = {}
local function findStand(g, id)
	for _, d in workspace:GetDescendants() do
		if (d:IsA("Model") or d:IsA("BasePart")) and d:GetAttribute("BannerId") == id then
			local part = g.SS.partOf(d)
			if part then return part end
		end
	end
end
local function unlockStep()
	if game.PlaceId ~= OVERWORLD_PLACE or Toggles.AutoRaid.Value or Toggles.AutoBoss.Value then return end
	local g = bind()
	if not (g.N and g.Data and g.BR and g.SS) then return end
	local progress = { unlocked = g.Data:get("UnlockedBanners") or {}, cleared = g.Data:get("ClearedBosses") or {} }
	for _, id in BANNER_WORLDS do
		if g.BR.canUnlock(id, progress) and (bannerBlockedUntil[id] or 0) < os.clock() then
			raidBusy, FS.unlockHeld = true, true -- the farm must not drag us away from the stand
			setBit("claim", "Unlocking the " .. id .. " banner")
			local root = hrp()
			if not root then return end
			local stand = findStand(g, id)
			if not stand or flatDist(stand.Position, root.Position) > 400 then
				local ok, err = pcall(g.N.Overworld_Travel.InvokeServer, g.N.Overworld_Travel, id)
				if not ok then log("ERROR banner travel", id, err) end
				task.wait(4)
				stand, root = findStand(g, id), hrp()
			end
			if not (stand and root) then log("ERROR banner stand not found for", id) bannerBlockedUntil[id] = os.clock() + 120 return end
			local hum = LP.Character and LP.Character:FindFirstChildOfClass("Humanoid")
			for _ = 1, 60 do
				if flatDist(stand.Position, root.Position) <= 14 then break end
				if hum then hum:MoveTo(Vector3.new(stand.Position.X, root.Position.Y, stand.Position.Z)) end
				task.wait(1)
			end
			local dist = math.floor(flatDist(stand.Position, root.Position))
			local ok, res = pcall(g.N.UnlockBanner.InvokeServer, g.N.UnlockBanner, id)
			task.wait(1)
			local nowUnlocked = (g.Data:get("UnlockedBanners") or {})[id]
			log("INFO banner unlock", id, "dist", dist, "ok", tostring(ok), "res", tostring(res), "unlocked", tostring(nowUnlocked))
			if not nowUnlocked then bannerBlockedUntil[id] = os.clock() + 300 end
			return -- one banner per step; the next one is picked up next time
		end
	end
end
task.spawn(function()
	waitReady()
	while alive do
		if Toggles.AutoUnlockBanners.Value then
			local ok, err = xpcall(unlockStep, debug.traceback)
			if FS.unlockHeld then raidBusy, FS.unlockHeld = false, false end -- only release what this loop took (it used to clear every other feature's hold too)
			if not ok then log("ERROR banners", err) task.wait(3) end
		end
		task.wait(8)
	end
end)

-- ===== ANTI-AFK (always on, no toggle) =====
local idled = LP.Idled:Connect(function()
	VirtualUser:CaptureController()
	VirtualUser:ClickButton2(Vector2.new())
end)

-- ===== MISC =====
local misc = Tabs.Misc:AddLeftGroupbox("Utility", "wrench")

-- ===== PERFORMANCE =====
-- Performance Mode (client-side only, nothing is sent to the server): flat colours, no textures, no effects/lights/sounds, decorations removed, and every model that
-- is not your own character shown as a coloured block of the same size. Playable stays the rule: parts you can stand on or touch, anything tagged, anything with
-- attributes or a prompt, and everything under a "Behaviour" folder is kept. Turning it off restores quality, lighting and 3D rendering; removed objects come back
-- after a rejoin. Optional "Turn off 3D rendering" draws nothing at all (black screen). FPS cap uses the executor's setfpscap (0 = unlimited).
local pf = Tabs.Misc:AddLeftGroupbox("Performance", "gauge")
pf:AddToggle("PerfMode", { Text = "Performance Mode", Default = false, Tooltip = "Flat colours, no effects, no decorations, other models as coloured blocks. Removed objects return after a rejoin." })
pf:AddToggle("PerfNo3D", { Text = "Turn off 3D rendering", Default = false })
pf:AddSlider("FpsCap", { Text = "FPS cap (0 = unlimited)", Default = 0, Min = 0, Max = 240, Rounding = 0 })
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local function applyFps()
	if setfpscap then
		local ok, err = pcall(setfpscap, Options.FpsCap.Value)
		if not ok then log("ERROR fps cap", err) end
	end
end
Options.FpsCap:OnChanged(applyFps)
task.delay(2, applyFps) -- after the saved config has loaded
Toggles.PerfNo3D:OnChanged(function()
	local ok, err = pcall(RunService.Set3dRenderingEnabled, RunService, not Toggles.PerfNo3D.Value)
	if not ok then log("ERROR 3d rendering", err) end
end)

QX.PERF_SETTINGS = { Graphics = "Low", OwnEffects = false, OtherPlayersEffects = false, ScreenEffects = "Off", SimpleDamageNumbers = true, CameraShake = false }
local DROP = { Decal = true, Texture = true, SurfaceAppearance = true, ParticleEmitter = true, Trail = true, Beam = true, Fire = true, Smoke = true, Sparkles = true,
	Highlight = true, PointLight = true, SpotLight = true, SurfaceLight = true, ForceField = true, Explosion = true }
local perfStats = { parts = 0, blocks = 0, removed = 0, errors = 0 }
local blocked = setmetatable({}, { __mode = "k" })

local function isCharacterModel(m) return m:IsA("Model") and (m:FindFirstChildOfClass("Humanoid") or m:FindFirstChildOfClass("AnimationController")) ~= nil end
local function underMine(d) return LP.Character and d:IsDescendantOf(LP.Character) end
local function inBehaviour(d)
	local a = d.Parent
	while a and a ~= workspace do
		if a.Name == "Behaviour" then return true end
		a = a.Parent
	end
	return false
end
local function inCharacter(d) -- part of a unit / enemy / player rig
	local a = d.Parent
	while a and a ~= workspace do
		if isCharacterModel(a) then return true end
		a = a.Parent
	end
	return false
end
local function keepPart(d) -- parts that carry behaviour must survive
	if #d:GetTags() > 0 or next(d:GetAttributes()) ~= nil or inBehaviour(d) then return true end
	return d:FindFirstChildWhichIsA("ProximityPrompt") ~= nil or d:FindFirstChildWhichIsA("ClickDetector") ~= nil
end
local function blockify(model)
	if blocked[model] or underMine(model) or model:FindFirstChild("PerfBlock") then return end
	blocked[model] = true
	local ok, err = pcall(function()
		local cf, size = model:GetBoundingBox()
		if size.X > 30 or size.Y > 30 or size.Z > 30 then return end -- a rig is never this big; a giant block would hide the map (WindShakeGroup foliage did)
		local primary = model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
		if not primary then return end
		local hue = 0
		for i = 1, #model.Name do hue = (hue * 31 + model.Name:byte(i)) % 360 end -- one colour per kind of model
		local block = Instance.new("Part")
		block.Name = "PerfBlock"
		block.Size = size
		block.Color = Color3.fromHSV(hue / 360, 0.55, 0.9)
		block.Material = Enum.Material.SmoothPlastic
		block.CastShadow, block.CanCollide, block.CanQuery, block.CanTouch, block.Massless = false, false, false, false, true
		block.CFrame = cf
		block.Parent = model
		local weld = Instance.new("WeldConstraint")
		weld.Part0, weld.Part1, weld.Parent = primary, block, block
		for _, p2 in model:GetDescendants() do
			if p2:IsA("BasePart") and p2 ~= block then p2.Transparency = 1 p2.CastShadow = false end
		end
		perfStats.blocks += 1
	end)
	if not ok then perfStats.errors += 1 log("ERROR perf blockify", err) end
end
local function isBuilding(d) -- numbered decoration houses/towers in a map's Geometry folder, with nothing the game reacts to inside
	if not (d:IsA("Model") and d.Name:match("^%d+_") and d.Parent and d.Parent.Name == "Geometry") or isCharacterModel(d) then return false end
	if next(d:GetAttributes()) ~= nil or #d:GetTags() > 0 then return false end
	for _, p in d:GetDescendants() do -- WindShake (sway) and WinId (window id) are the only marks seen on building parts, 2026-11-30; anything else is kept
		if p:IsA("ProximityPrompt") or p:IsA("ClickDetector") then return false end
		if p:IsA("BasePart") then
			for _, t in p:GetTags() do if t ~= "WindShake" then return false end end
			for k in p:GetAttributes() do if k ~= "WinId" then return false end end
			if inBehaviour(p) then return false end
		end
	end
	return true
end
local function perfInstance(d)
	if underMine(d) or d:IsA("Terrain") then return end
	if d.Name:find("Water") or (d.Parent and d.Parent.Name:find("Water")) then return end -- ClientWaterService spams "WaterFlat parent is locked" when these are destroyed
	local cls = d.ClassName
	if d.Parent and d.Parent.Name == "WindShakeGroups" then -- swaying foliage
		d:Destroy()
		perfStats.removed += 1
		return
	end
	if isBuilding(d) then
		d:Destroy()
		perfStats.removed += 1
		return
	end
	if DROP[cls] then
		d:Destroy()
		perfStats.removed += 1
	elseif d:IsA("Sound") then
		d.Volume = 0
	elseif d:IsA("BasePart") then
		perfStats.parts += 1
		if d:IsA("MeshPart") then d.TextureID = "" d.RenderFidelity = Enum.RenderFidelity.Performance end
		if d.MaterialVariant ~= "" then d.MaterialVariant = "" end
		d.Material, d.Reflectance, d.CastShadow = Enum.Material.SmoothPlastic, 0, false
		if not d.CanCollide and d.Transparency < 1 and not keepPart(d) and not inCharacter(d) then
			d:Destroy()
			perfStats.removed += 1
		end
	elseif d:IsA("Animator") then -- cosmetic animations of everything but our own rig (the server owns combat)
		for _, t in d:GetPlayingAnimationTracks() do t:Stop(0) end
		d.AnimationPlayed:Connect(function(t) if Toggles.PerfMode.Value then t:Stop(0) end end)
	elseif d:IsA("Model") and isCharacterModel(d) then
		task.defer(blockify, d)
	end
end
local perfConn, perfSaved
local function perfOn()
	perfSaved = perfSaved or {
		quality = settings().Rendering.QualityLevel, shadows = Lighting.GlobalShadows,
	}
	pcall(function() settings().Rendering.QualityLevel = Enum.QualityLevel.Level01 end)
	pcall(function() Lighting.GlobalShadows = false end)
	for _, e in Lighting:GetDescendants() do
		if e:IsA("PostEffect") or e:IsA("Atmosphere") or e:IsA("Clouds") or e:IsA("Sky") then
			if e:IsA("PostEffect") then e.Enabled = false else e:Destroy() end
		end
	end
	pcall(function() if sethiddenproperty then sethiddenproperty(workspace.Terrain, "Decoration", false) end end)
	-- floor textures: terrain and parts take their look from the PBR MaterialVariants; detach them (kept in a list, put back when Performance Mode is turned off)
	pcall(function()
		local MS = game:GetService("MaterialService")
		perfSaved.use2022 = MS.Use2022Materials
		perfSaved.variants = perfSaved.variants or {}
		for _, v in MS:GetDescendants() do
			if v:IsA("MaterialVariant") then perfSaved.variants[#perfSaved.variants + 1] = { v, v.Parent } v.Parent = nil end
		end
		MS.Use2022Materials = false
	end)
	pcall(function() workspace.Terrain.WaterWaveSize, workspace.Terrain.WaterReflectance = 0, 0 end)
	-- the game's own Settings > Effects section, applied with ClientSettingsService.Preview: on this screen only, nothing is saved to the account
	local okE, errE = pcall(function()
		local CSS = require(game:GetService("ReplicatedStorage").Client.services.ClientSettingsService)
		for id, v in QX.PERF_SETTINGS do CSS.Preview(id, v) end
		perfSaved.effects = true
	end)
	if not okE then log("ERROR perf effects", errE) end
	perfConn = workspace.DescendantAdded:Connect(function(d) perfInstance(d) end)
	-- our own rig: invisible (client only, collision and physics untouched) and no clothes/accessories to render; it respawns with every place load
	local function hideMine(c)
		for _, d in c:GetDescendants() do
			if d:IsA("BasePart") then if d.Name ~= "PerfBlock" then d.Transparency = 1 end elseif d:IsA("Accessory") or d:IsA("Clothing") or d:IsA("Decal") or d:IsA("ParticleEmitter") or d:IsA("Trail") then d:Destroy() end
		end
	end
	local function watchMine(c)
		pcall(hideMine, c)
		pcall(function() -- a white block of the rig's size so we still see where we are (other units get coloured blocks)
			local root = c:WaitForChild("HumanoidRootPart", 5)
			if not root or c:FindFirstChild("PerfBlock") then return end
			local cf, size = c:GetBoundingBox()
			local b = Instance.new("Part")
			b.Name, b.Size, b.Color, b.Material = "PerfBlock", size, Color3.new(1, 1, 1), Enum.Material.SmoothPlastic
			b.CastShadow, b.CanCollide, b.CanQuery, b.CanTouch, b.Massless = false, false, false, false, true
			b.CFrame = cf
			local w = Instance.new("WeldConstraint")
			w.Part0, w.Part1, w.Parent = root, b, b
			b.Parent = c
		end)
		task.spawn(function() -- the game fades the rig back in after a spawn, so keep it hidden
			while c.Parent and Toggles.PerfMode.Value and perfSaved do task.wait(1) pcall(hideMine, c) end
		end)
		perfSaved.mineConn = c.DescendantAdded:Connect(function()
			if Toggles.PerfMode.Value then task.defer(function() pcall(hideMine, c) end) end
		end)
	end
	if LP.Character then watchMine(LP.Character) end
	perfSaved.charConn = LP.CharacterAdded:Connect(function(c) if Toggles.PerfMode.Value then watchMine(c) end end)
	task.spawn(function() -- sweep what is already there, in slices so the game does not freeze
		local n = 0
		for _, d in workspace:GetDescendants() do
			if not Toggles.PerfMode.Value then return end
			local ok, err = pcall(perfInstance, d)
			if not ok then perfStats.errors += 1 log("ERROR perf", err) end
			n += 1
			if n % 1500 == 0 then task.wait() end
		end
		log("INFO perf sweep done", "parts", perfStats.parts, "blocks", perfStats.blocks, "removed", perfStats.removed, "errors", perfStats.errors)
	end)
end
local function perfOff()
	if perfConn then perfConn:Disconnect() perfConn = nil end
	if perfSaved then
		if perfSaved.effects then pcall(function() -- back to the values saved on the account
			local RSv = game:GetService("ReplicatedStorage")
			local CSS = require(RSv.Client.services.ClientSettingsService)
			local saved = require(RSv.Packages.Fusion).peek(require(RSv.Client.services.ClientDataService).Fusion.Settings) or require(RSv.Config.SettingsConfig).defaults
			for id in QX.PERF_SETTINGS do if saved[id] ~= nil then CSS.Preview(id, saved[id]) end end
		end) end
		if perfSaved.mineConn then perfSaved.mineConn:Disconnect() end
		if perfSaved.charConn then perfSaved.charConn:Disconnect() end
		pcall(function()
			local pb = LP.Character:FindFirstChild("PerfBlock")
			if pb then pb:Destroy() end
			for _, d in LP.Character:GetDescendants() do if d:IsA("BasePart") and d.Name ~= "HumanoidRootPart" then d.Transparency = 0 end end
		end)
		pcall(function() settings().Rendering.QualityLevel = perfSaved.quality end)
		pcall(function() Lighting.GlobalShadows = perfSaved.shadows end)
		pcall(function()
			local MS = game:GetService("MaterialService")
			for _, pair in perfSaved.variants or {} do pair[1].Parent = pair[2] end
			perfSaved.variants = {}
			if perfSaved.use2022 ~= nil then MS.Use2022Materials = perfSaved.use2022 end
		end)
	end
end
-- Never touch the world while the game is still booting: the game's own loading screen (JoinLoadingScreen) stuck at 32% "Syncing the world" on 2026-11-30
-- when the saved Performance Mode ran its sweep at game start. game:IsLoaded() is true long before the game's boot ends, so wait for the loading screen to go.
local perfToken = 0
Toggles.PerfMode:OnChanged(function()
	perfToken += 1
	local mine = perfToken
	if not Toggles.PerfMode.Value then
		local ok, err = pcall(perfOff)
		if not ok then log("ERROR perf toggle", err) end
		return
	end
	task.spawn(function()
		local t0 = os.clock()
		while mine == perfToken and not gameReady() and os.clock() - t0 < 600 do task.wait(1) end
		if mine ~= perfToken then return end
		if os.clock() - t0 > 1 then task.wait(8) end -- let the game finish its first frames
		if mine ~= perfToken then return end
		log("INFO perf mode starting after", math.floor(os.clock() - t0), "s")
		local ok, err = pcall(perfOn)
		if not ok then log("ERROR perf toggle", err) end
	end)
end)
Library:OnUnload(function() if perfConn then perfConn:Disconnect() end if perfSaved and perfSaved.mineConn then perfSaved.mineConn:Disconnect() end if perfSaved and perfSaved.charConn then perfSaved.charConn:Disconnect() end pcall(RunService.Set3dRenderingEnabled, RunService, true) end)

-- ===== Launcher: a HUD button that looks like the game's own side buttons and opens/closes this window =====
-- The side buttons change per place (raid: Quests/Results/Forfeit; hub: many more), so the clone goes into HUD.Left.Buttons (a vertical list the game sizes itself),
-- last in order, instead of a grid cell. Found live 2026-12-03: Buttons holds UIListLayout + Grid + SeasonPass. The game rebuilds its HUD on place change, so a 1 s watcher re-adds it.
task.spawn(function()
	local clone, wrap, wrapScale
	local lg = Instance.new("ScreenGui")
	lg.Name = "ZenoLauncher" lg.ResetOnSpawn = false lg.DisplayOrder = 5 lg.IgnoreGuiInset = true lg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	lg.Parent = LP.PlayerGui
	local function hudButtons()
		local h = LP.PlayerGui:FindFirstChild("HUD")
		local l = h and h:FindFirstChild("Left")
		return l and l:FindFirstChild("Buttons")
	end
	local function build()
		local btns = hudButtons()
		local grid = btns and btns:FindFirstChild("Grid")
		local tpl = grid and (grid:FindFirstChild("Quests") or grid:FindFirstChildWhichIsA("Frame"))
		if not tpl then return end
		clone = tpl:Clone()
		for _, d in clone:GetDescendants() do
			if d:IsA("LuaSourceContainer") then d:Destroy() end
			if d:IsA("ImageLabel") and (d.Name == "Icon" or d.Name == "Copy1" or d.Name == "Copy2") then d.Image = "rbxassetid://114564903327886" end
		end
		local lbl = clone:FindFirstChild("ButtonLabel", true)
		if lbl then lbl.Text = "Zeno" end
		clone.Name = "ZenoButton"
		clone.AnchorPoint = Vector2.zero -- the grid cell template may carry an anchor that shifts it
		clone.Visible = true
		local click = clone:FindFirstChild("Button", true)
		if click then click.MouseButton1Click:Connect(function() Library:Toggle() end) end
		-- the game draws these buttons inside two UIScales, so the clone gets a 126 px wrapper that we scale ourselves
		wrap = Instance.new("Frame")
		wrap.Name = "ZenoButtonHost" wrap.BackgroundTransparency = 1 wrap.Size = UDim2.fromOffset(126, 126)
		wrapScale = Instance.new("UIScale") wrapScale.Parent = wrap
		clone.Size = UDim2.fromOffset(126, 126)
		clone.Position = UDim2.new()
		clone.Parent = wrap
		wrap.Parent = lg
	end
	-- Placement: under the game's own side buttons while the HUD is on screen (their number changes per place), otherwise a fixed spot on the left, so the button is always there.
	local function place()
		local btns = hudButtons()
		local grid = btns and btns:FindFirstChild("Grid")
		local size = 97
		local x, y = 22, workspace.CurrentCamera.ViewportSize.Y * 0.5
		if btns and grid and btns.AbsolutePosition.X >= 0 and btns.AbsolutePosition.Y > 0 then
			local tpl = grid:FindFirstChild("Quests") or grid:FindFirstChildWhichIsA("Frame")
			if tpl and tpl.AbsoluteSize.X > 0 then size = tpl.AbsoluteSize.X end
			x = btns.AbsolutePosition.X
			local bottom = grid.Visible and (grid.AbsolutePosition.Y + grid.AbsoluteSize.Y) or btns.AbsolutePosition.Y
			local sp = btns:FindFirstChild("SeasonPass")
			if sp and sp.Visible then bottom = math.max(bottom, sp.AbsolutePosition.Y + sp.AbsoluteSize.Y) end
			y = bottom + 10
			y += game:GetService("GuiService"):GetGuiInset().Y -- measured live 2026-12-03: the HUD reports positions without the top bar, our gui starts at the screen edge
		end
		wrapScale.Scale = size / 126
		wrap.Position = UDim2.fromOffset(x, y)
	end
	local function keyText() -- the badge on the game's own buttons shows the key (M, J, H ...); ours follows the menu keybind setting
		local k = Options.MenuKeybind and Options.MenuKeybind.Value or "P"
		return (k:gsub("^Right", "R"):gsub("^Left", "L"):gsub("Control", "Ctrl"))
	end
	while alive do
		local ok, err = xpcall(function()
			if not (clone and clone:IsDescendantOf(game)) then build() end
			if clone then
				place()
				local kl = clone:FindFirstChild("Key", true)
				if kl and kl:IsA("TextLabel") and kl.Text ~= keyText() then kl.Text = keyText() end
			end
		end, debug.traceback)
		if not ok then log("ERROR launcher", err) task.wait(5) end
		task.wait(0.5)
	end
	lg:Destroy()
end)

-- ===== SETTINGS + per-account autosave =====
local set = Tabs.Settings:AddLeftGroupbox("Menu", "wrench")
set:AddLabel("Menu keybind"):AddKeyPicker("MenuKeybind", { Default = "P", NoUI = true, Text = "Menu keybind" })
set:AddButton("Unload", function() Library:Unload() end)
Library.ToggleKeybind = Options.MenuKeybind

-- UI opacity: fades the window's backgrounds, images and outlines (text stays solid so it stays readable). Originals are remembered so
-- 100% restores the look exactly. Popups created later (dropdown lists) keep their normal look.
local uiOriginal = setmetatable({}, { __mode = "k" })
local function applyOpacity(op)
	if NATIVE then return end -- the game's own window has fixed looks
	local gui = (gethui and gethui() or game:GetService("CoreGui")):FindFirstChild("Obsidian")
	if not gui then return end
	local fade = 1 - op
	for _, d in gui:GetDescendants() do
		local o = uiOriginal[d]
		if not o then
			o = {}
			if d:IsA("GuiObject") then
				o.bg = d.BackgroundTransparency
				if d:IsA("ImageLabel") or d:IsA("ImageButton") then o.img = d.ImageTransparency end
			elseif d:IsA("UIStroke") then
				o.stroke = d.Transparency
			end
			uiOriginal[d] = o
		end
		if o.bg then d.BackgroundTransparency = o.bg + (1 - o.bg) * fade end
		if o.img then d.ImageTransparency = o.img + (1 - o.img) * fade end
		if o.stroke then d.Transparency = o.stroke + (1 - o.stroke) * fade end
	end
end
if not NATIVE then -- the game's own window has no opacity setting
set:AddSlider("UiOpacity", {
	Text = "UI Opacity", Default = 100, Min = 20, Max = 100, Rounding = 0, Suffix = "%",
	Callback = function(v) applyOpacity(v / 100) end,
})
task.delay(2, function() applyOpacity(Options.UiOpacity.Value / 100) end) -- after the saved config has loaded
end

if not NATIVE then ThemeManager:SetLibrary(Library) end
SaveManager:SetLibrary(Library)
-- Everything is saved, colours and menu key included; only the theme/config pickers (lists of files, not settings) are left out.
SaveManager:SetIgnoreIndexes({ "ThemeManager_ThemeList", "ThemeManager_CustomThemeList", "ThemeManager_CustomThemeName", "ThemeManager_ThemeJSON" })
if not NATIVE then ThemeManager:SetFolder(ROOT) end
SaveManager:SetFolder(ROOT)
SaveManager:SetSubFolder(tostring(LP.UserId)) -- one config folder per account
if not NATIVE then SaveManager:BuildConfigSection(Tabs.Settings) ThemeManager:ApplyToTab(Tabs.Settings) end

local AUTO = "autosave"
local autoPath = ROOT .. "/settings/" .. LP.UserId .. "/" .. AUTO .. ".json"
if isfile(autoPath) then
	QX.restoring = true -- see QX.off: no toggle may switch another off while the file is being put back
	local ok, err = SaveManager:Load(AUTO)
	task.delay(2, function() QX.restoring = false end) -- every element is applied from a deferred call, so the flag outlives them
	if not ok then log("ERROR autosave load", err) end
	-- diagnostic: what the file held versus what the hub shows a few seconds after the (deferred) load. pendingRestore itself is filled near the top of the file,
	-- before RaidTier/FeedUnits/FeedFruit's dropdowns are built; see the comment there.
	local okj, data = pcall(function() return game:GetService("HttpService"):JSONDecode(readfile(autoPath)) end)
	local fileRaid, fileTier
	if okj and type(data) == "table" then for _, o in data.objects or {} do if o.idx == "AutoRaid" then fileRaid = o.value elseif o.idx == "RaidTier" then fileTier = o.value end end end
	task.delay(3, function()
		log("INFO autosave: file AutoRaid", tostring(fileRaid), "RaidTier", tostring(fileTier), "| live AutoRaid", tostring(Toggles.AutoRaid.Value), "RaidTier", tostring(Options.RaidTier.Value))
	end)
end
task.delay(4, function() -- after the deferred config load
	local kb = Options.MenuKeybind
	if kb and (kb.Value == "RightShift" or kb.Value == "RightControl") then kb:SetValue("P") end
end)
local function mayAutosave() -- never write the defaults over a saved value that has not been restored yet (gives up after 2 minutes), nor a half torn-down config
	if not (Toggles.AutoRaid and Toggles.AutoFarm and Options.RaidTier and Options.Priority) then return false end -- AutoRaid/AutoFarm are toggles, the others options
	if QX.restoring then return false end
	return next(pendingRestore) == nil or os.clock() - startedAt > 120
end
function QX.saveConfig() -- every 5 s, and when a teleport starts (the hub is reloaded in the next place and does not save on unload: changes of the last seconds were lost)
	if not alive then return end -- a stale copy must not write its torn-down settings over the file
	if mayAutosave() then
		if isfile(autoPath) then -- the file as it is now (the last save) becomes the good copy, if it is whole
			local okb, txt = pcall(readfile, autoPath)
			local okd, d = pcall(function() return game:GetService("HttpService"):JSONDecode(txt) end)
			if okb and okd and type(d) == "table" and type(d.objects) == "table" then pcall(writefile, autoPath .. ".bak", txt) end
		end
		local ok, err = pcall(SaveManager.Save, SaveManager, AUTO)
		if not ok then log("ERROR autosave", err) end
	else
		local waiting = {}
		for k in pendingRestore do waiting[#waiting + 1] = k end
		log("INFO autosave skipped: waiting for", table.concat(waiting, ","), "complete", tostring(Toggles.AutoRaid ~= nil and Options.RaidTier ~= nil and Options.Priority ~= nil)) -- deduplicated by the log
	end
end
task.spawn(function() -- shortcut: re-saves every 5 s instead of on change; fine for a handful of settings
	while alive do
		task.wait(5)
		QX.saveConfig()
	end
end)
QX.teleportSave = LP.OnTeleport:Connect(function(state)
	if state == Enum.TeleportState.Started or state == Enum.TeleportState.InProgress then QX.saveConfig() end
end)

local function unload()
	alive = false
	if QX.teleportSave then QX.teleportSave:Disconnect() end
	-- No save here: by the time Library:Unload() calls this the settings are already torn down, so it wrote an almost empty file and the next start lost everything
	-- (found 2026-11-30). The 5 s autosave keeps the file current.
	idled:Disconnect()
	env.ACXUnload = nil
end
env.ACXUnload = function() Library:Unload() end
Library:OnUnload(unload)
