-- Anime Champions X hub. Obsidian UI (same as the old Chest Hunter), blue accent, config autosaved per account.
-- Feature loops are added in the FEATURES section once the real remotes are confirmed after release.
local Players = game:GetService("Players")
local VirtualUser = game:GetService("VirtualUser")
local LP = Players.LocalPlayer
local env = getgenv()

if game.GameId ~= 10778033190 then -- Anime Champions X only (the lobby, hub and every instance share this GameId)
	warn("[Zeno Hub] This script only runs in Anime Champions X.")
	return
end

if env.ACXUnload then pcall(env.ACXUnload) end -- re-running replaces the old copy

local REPO = "https://raw.githubusercontent.com/deividcomsono/Obsidian/67c9cde7647456d60eec215257e938fbbe8688be/"
local ROOT = "AnimeChampionsX"
local CACHE = ROOT .. "/Cache"
if not isfolder(ROOT) then makefolder(ROOT) end
if not isfolder(CACHE) then makefolder(CACHE) end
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
local Library = fetch("Library.lua")
local ThemeManager = fetch("addons/ThemeManager.lua")
local SaveManager = fetch("addons/SaveManager.lua")

-- dark navy panels, light-ish blue accent
Library.Scheme.BackgroundColor = Color3.fromRGB(14, 20, 33)
Library.Scheme.MainColor = Color3.fromRGB(22, 31, 49)
Library.Scheme.OutlineColor = Color3.fromRGB(40, 56, 84)
Library.Scheme.AccentColor = Color3.fromRGB(96, 165, 250)

env.ACXLib = Library -- handle for remote control/testing from the executor
local Options, Toggles = Library.Options, Library.Toggles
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

-- Target priority over any candidate list: { { hp = number, pos = Vector3, ref = any }, ... }. Ties go to the earlier entry.
local PRIORITIES = { "Nearest", "Lowest HP", "Highest HP" }
local function pickTarget(list, mode, from)
	local best, bestKey
	for _, t in list do
		local key = mode == "Lowest HP" and t.hp or mode == "Highest HP" and -t.hp or (t.pos - from).Magnitude
		if not bestKey or key < bestKey then best, bestKey = t, key end
	end
	return best
end
do -- self-check, runs on every load
	local L = { { hp = 50, pos = Vector3.new(10, 0, 0) }, { hp = 10, pos = Vector3.new(30, 0, 0) }, { hp = 90, pos = Vector3.new(20, 0, 0) } }
	assert(pickTarget(L, "Nearest", Vector3.zero).hp == 50)
	assert(pickTarget(L, "Lowest HP", Vector3.zero).hp == 10)
	assert(pickTarget(L, "Highest HP", Vector3.zero).hp == 90)
	assert(pickTarget({}, "Nearest", Vector3.zero) == nil)
end

-- Numbered priority list with arrows (same widget as the Anime Adventures hub): type a number or use the arrows to move a row.
-- o.items = { { key, text, icon } ... } in default order; o.get() -> saved keys in priority order; o.set(keys) saves them.
local function rankList(lib, box, id, o)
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
	AutoShow = true,
	Size = UDim2.fromOffset(820, 560),
	CornerRadius = 12,
	Font = Enum.Font.GothamMedium,
	TabButtonsStyle = { Gap = 2, Padding = 6, CornerRadius = 8, Indicator = false, IndicatorWidth = 2, IndicatorHeight = 20 },
	Animations = { ToggleWindow = false, TabSwitch = true, Groupbox = false, Dropdown = true, KeyPicker = false },
})
local Tabs = {
	Farm = Window:AddTab("Farm", "swords"),
	Raid = Window:AddTab("Raid", "castle"),
	Summon = Window:AddTab("Summon", "sparkles"),
	Quests = Window:AddTab("Quests", "scroll"),
	Misc = Window:AddTab("Misc", "ellipsis"),
	Settings = Window:AddTab("Settings", "settings"),
}

-- ===== FARM =====
local main = Tabs.Farm:AddLeftGroupbox("Farm", "swords")
local info = Tabs.Farm:AddRightGroupbox("Status", "info")
local status = info:AddLabel("Auto Farm: off", true)
local bits = { farm = "Auto Farm: off", summon = "", claim = "" }
local lastStatus = bits.farm
local function setBit(key, text) -- one status box for every feature; only touches the label on change, and never lets a label error stop a loop
	bits[key] = text
	local out = bits.farm
	if bits.summon ~= "" then out ..= "\n" .. bits.summon end
	if bits.claim ~= "" then out ..= "\n" .. bits.claim end
	if out ~= lastStatus then
		lastStatus = out
		pcall(status.SetText, status, out)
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
main:AddToggle("UseAbilities", { Text = "Use Abilities", Tooltip = "Fires every champion ability the moment it is ready.", Default = true })
main:AddToggle("TeleportToEnemies", { Text = "Teleport To Enemies", Tooltip = "Jumps next to a pack that is too far away to be ordered.", Default = true })

local OVERWORLD_PLACE = 78266264678775 -- hub + Blue Planet; boss and stage fights run in other place instances
local G -- the game's own modules, bound on first use so the hub still loads in places that lack them
local function bind()
	if G then return G end
	local ok, res = pcall(function()
		local RS = game:GetService("ReplicatedStorage")
		return {
			world = require(RS.Shared.ecs.world),
			C = require(RS.Shared.Components),
			TU = require(RS.Shared.utils.TeamUtils),
			Packs = require(RS.Shared.combat.Packs),
			rep = require(RS.Client.replicator),
			N = require(RS.Network),
			Orders = require(RS.Client.services.ClientUnitOrderService),
			Data = require(RS.Client.services.ClientDataService).GetStore(),
			MAX = require(RS.Config.CombatConfig).ATTACK_ORDER.MAX_DISTANCE,
		}
	end)
	if ok then G = res end
	return G
end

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

local function farmStep()
	local g = bind()
	if not g then setStatus("Auto Farm: no combat in this place") return end
	local root = hrp()
	if not root then return end
	local me
	for i, v in g.world:query(g.C.Player) do if v == LP then me = i break end end
	if not me then return end
	local up, down = teamState(g, me)
	if down > 0 and down >= up then -- most of the team is down: call them back and let them recover instead of feeding them to the next pack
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
					local hp = 0
					for _, m in g.Packs.activeMembers(pack) do hp += g.world:get(m, g.C.CurrentHealth) or 0 end
					list[#list + 1] = { hp = hp, pos = cen, ref = pack }
				end
			end
		end
	end
	local reach = g.MAX - 15 -- flat distance an attack order can cover (the game's limit is 120)
	local t = pickTarget(list, Options.Priority.Value, root.Position)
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
	if Toggles.UseAbilities.Value then
		for _, id in g.Data:get("EquippedChampions") or {} do
			if g.Orders.AbilityReady(id) then g.Orders.ActivateAbility(id) end
		end
	end
	setStatus(("Auto Farm: on\nKills: %s\nEnemy packs: %d"):format(tostring((g.Data:get("Stats") or {}).TotalKills), #list))
end

task.spawn(function()
	while alive do
		if Toggles.AutoFarm.Value then
			local ok, err = xpcall(farmStep, debug.traceback)
			if not ok then warn("[Zeno Hub] farm:", err) end
		end
		task.wait(1)
	end
end)

-- ===== AUTO SUMMON =====
-- PullFromBanner works from anywhere and has no reveal animation; the gem budget survives rejoins (saved per account).
local sm = Tabs.Summon:AddLeftGroupbox("Auto Summon", "sparkles")
local spentFile = ROOT .. "/summon_spent_" .. LP.UserId .. ".txt"
local spent = tonumber(isfile(spentFile) and readfile(spentFile)) or 0
local pullPrice = 100 -- gems per pull until the first real pull shows the actual price
sm:AddToggle("AutoSummon", {
	Text = "Auto Summon",
	Tooltip = "Summons from anywhere until the gem budget is used up or gems would drop below the reserve, then switches itself off.",
	Default = false,
})
sm:AddDropdown("SummonBanner", { Text = "Banner", Values = { "alien", "pirate", "ninja", "city", "ant" }, Default = 1 })
sm:AddDropdown("SummonCount", { Text = "Pulls per summon", Values = { "1", "10" }, Default = 2 })
sm:AddDropdown("SummonBooster", { Text = "Luck booster", Tooltip = "Used on 10-pulls only, one booster per summon.", Values = { "None", "luck_booster", "super_luck_booster", "ultra_luck_booster" }, Default = 1 })
sm:AddSlider("GemReserve", { Text = "Keep at least (gems)", Default = 5000, Min = 0, Max = 100000, Rounding = 0 })
sm:AddSlider("GemBudget", { Text = "Total to spend (gems)", Default = 1000, Min = 0, Max = 100000, Rounding = 0 })
sm:AddButton("Reset spent counter", function()
	spent = 0
	pcall(writefile, spentFile, "0")
	setBit("summon", "Summon: counter reset")
end)

task.spawn(function()
	while alive do
		if Toggles.AutoSummon.Value then
			local ok, err = xpcall(function()
				local g = bind()
				if not g then return end
				local banner, count = Options.SummonBanner.Value, tonumber(Options.SummonCount.Value)
				if not (g.Data:get("UnlockedBanners") or {})[banner] then
					setBit("summon", "Summon: unlock the " .. banner .. " banner in game first")
					return
				end
				local items = g.Data:get("Items") or {}
				local before = items.gems or 0
				local worst = pullPrice * count -- starts at the 100-gem default; replaced by the real price read back after the first pull
				if before - worst < Options.GemReserve.Value then
					setBit("summon", "Summon: stopped at the gem reserve")
					Toggles.AutoSummon:SetValue(false)
					return
				end
				if spent + worst > Options.GemBudget.Value then
					setBit("summon", ("Summon: budget used (%d gems)"):format(spent))
					Toggles.AutoSummon:SetValue(false)
					return
				end
				local booster = Options.SummonBooster.Value
				if booster == "None" or count ~= 10 or (items[booster] or 0) < 1 then booster = nil end
				local pulled, res = pcall(g.N.PullFromBanner.InvokeServer, g.N.PullFromBanner, banner, count, booster)
				task.wait(1)
				if pulled and res then
					local cost = math.max(0, before - ((g.Data:get("Items") or {}).gems or before))
					if cost > 0 then pullPrice = cost / count end
					spent += cost
					pcall(writefile, spentFile, tostring(spent))
					setBit("summon", ("Summon: spent %d gems"):format(spent))
				else
					setBit("summon", "Summon: pull refused")
					task.wait(5)
				end
			end, debug.traceback)
			if not ok then warn("[Zeno Hub] summon:", err) end
		end
		task.wait(2)
	end
end)

-- ===== AUTO CLAIM =====
local cl = Tabs.Quests:AddLeftGroupbox("Auto Claim", "gift")
cl:AddToggle("AutoClaim", {
	Text = "Auto Claim",
	Tooltip = "Every 30 s claims finished quests, Champion Pass rewards, milestones and the daily bonus.",
	Default = true,
})
local function claimAll()
	local g = bind()
	if not g then return end
	local function try(name, ...)
		local r = g.N[name]
		pcall(r.InvokeServer, r, ...)
	end
	try("ClaimAllSeasonPass")
	try("ClaimAllMilestones")
	try("ClaimDailyBonus")
	for id in g.Data:get("QuestProgress") or {} do -- refused politely until the quest is complete
		try("ClaimQuest", id)
		task.wait(0.3)
	end
	setBit("claim", "Last claim: " .. os.date("%H:%M:%S"))
end
task.spawn(function()
	task.wait(10)
	while alive do
		if Toggles.AutoClaim.Value then
			local ok, err = xpcall(claimAll, debug.traceback)
			if not ok then warn("[Zeno Hub] claim:", err) end
		end
		task.wait(30)
	end
end)

-- ===== RAID CARDS =====
-- Between raid stages the game offers 2-3 boon cards (RaidRun.getBoon). Priority slot 1 is preferred over slot 2, and so on; if none of
-- the offered cards is on the list the first one is taken. The vote is followed by "ready for the next stage".
local CARD_ITEMS = { -- default priority = this order
	{ key = "second_wind", text = "Second Wind", icon = "heart-pulse" }, { key = "overload", text = "Overload", icon = "zap" },
	{ key = "giant_slayer", text = "Giant Slayer", icon = "swords" }, { key = "killer_instinct", text = "Killer Instinct", icon = "crosshair" },
	{ key = "elemental_fury", text = "Elemental Fury", icon = "flame" }, { key = "hold_the_line", text = "Hold the Line", icon = "shield" },
	{ key = "finisher", text = "Finisher", icon = "axe" }, { key = "showdown", text = "Showdown", icon = "trophy" },
	{ key = "shatter", text = "Shatter", icon = "hammer" }, { key = "deadeye", text = "Deadeye", icon = "target" },
	{ key = "behind_the_shield", text = "Behind the Shield", icon = "shield-check" }, { key = "mend", text = "Mend", icon = "heart" },
	{ key = "double_dose", text = "Double Dose", icon = "skull" }, { key = "no_respite", text = "No Respite", icon = "hourglass" },
	{ key = "quickcast", text = "Quickcast", icon = "wand-sparkles" }, { key = "triage", text = "Triage", icon = "cross" },
	{ key = "grievous_wounds", text = "Grievous Wounds", icon = "heart-crack" }, { key = "antidote", text = "Antidote", icon = "syringe" },
	{ key = "steady_footing", text = "Steady Footing", icon = "footprints" },
}
local cardFile = ROOT .. "/cardorder_" .. LP.UserId .. ".txt" -- the order is saved per account next to the settings
local cardOrder = {}
if isfile(cardFile) then for id in readfile(cardFile):gmatch("[^,]+") do cardOrder[#cardOrder + 1] = id end end

local rd = Tabs.Raid:AddLeftGroupbox("Raid Cards", "castle")
rd:AddToggle("AutoCards", { Text = "Auto Pick Raid Cards", Tooltip = "Votes for the best offered card by the priority list on the right, then readies the next stage.", Default = true })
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
			pcall(function()
				local RS = game:GetService("ReplicatedStorage")
				local g = bind()
				if not g then return end
				local im = require(RS.Packages.Fusion).peek(require(RS.Client.services.ClientUIService.UIGlobals).RaidIntermission)
				if type(im) == "string" then -- the game keeps it as a JSON string
					local decoded, data = pcall(game:GetService("HttpService").JSONDecode, game:GetService("HttpService"), im)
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
					g.N.Raid_VoteCard:FireServer(best)
					task.wait(1.5)
					g.N.Raid_ReadyNextStage:FireServer()
				elseif type(im) == "table" and im.startedAt == votedAt then
					g.N.Raid_ReadyNextStage:FireServer() -- keep readying until the next stage actually starts
				end
			end)
		end
		task.wait(1)
	end
end)

-- ===== ANTI-AFK (always on, no toggle) =====
local idled = LP.Idled:Connect(function()
	VirtualUser:CaptureController()
	VirtualUser:ClickButton2(Vector2.new())
end)

-- ===== MISC =====
local misc = Tabs.Misc:AddLeftGroupbox("Utility", "wrench")

-- ===== SETTINGS + per-account autosave =====
local set = Tabs.Settings:AddLeftGroupbox("Menu", "wrench")
set:AddLabel("Menu keybind"):AddKeyPicker("MenuKeybind", { Default = "RightShift", NoUI = true, Text = "Menu keybind" })
set:AddButton("Unload", function() Library:Unload() end)
Library.ToggleKeybind = Options.MenuKeybind

ThemeManager:SetLibrary(Library)
SaveManager:SetLibrary(Library)
SaveManager:IgnoreThemeSettings()
SaveManager:SetIgnoreIndexes({ "MenuKeybind" })
ThemeManager:SetFolder(ROOT)
SaveManager:SetFolder(ROOT)
SaveManager:SetSubFolder(tostring(LP.UserId)) -- one config folder per account
SaveManager:BuildConfigSection(Tabs.Settings)
ThemeManager:ApplyToTab(Tabs.Settings)

local AUTO = "autosave"
if isfile(ROOT .. "/settings/" .. LP.UserId .. "/" .. AUTO .. ".json") then
	local ok, err = SaveManager:Load(AUTO)
	if not ok then warn("[ACX] autosave load failed:", err) end
end
task.spawn(function() -- shortcut: re-saves every 5 s instead of on change; fine for a handful of settings
	while alive do
		task.wait(5)
		pcall(SaveManager.Save, SaveManager, AUTO)
	end
end)

local function unload()
	alive = false
	pcall(SaveManager.Save, SaveManager, AUTO)
	idled:Disconnect()
	env.ACXUnload = nil
end
env.ACXUnload = function() Library:Unload() end
Library:OnUnload(unload)
