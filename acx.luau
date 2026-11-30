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

local Window = Library:CreateWindow({
	Title = "Zeno Hub", -- the sidebar is narrow; a longer title gets cut
	Footer = "per-account config: autosaved",
	ToggleKeybind = Enum.KeyCode.RightShift,
	Center = true,
	AutoShow = true,
	Size = UDim2.fromOffset(560, 400),
	CornerRadius = 12,
	Font = Enum.Font.GothamMedium,
})
local Tabs = {
	Main = Window:AddTab("Main", "swords"),
	Misc = Window:AddTab("Misc", "layout-grid"),
	Settings = Window:AddTab("Settings", "settings"),
}

-- ===== FARM =====
local main = Tabs.Main:AddLeftGroupbox("Farm", "swords")
local info = Tabs.Main:AddRightGroupbox("Status", "info")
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
	local t = pickTarget(list, Options.Priority.Value, root.Position)
	if t then
		local flat = Vector3.new(t.pos.X - root.Position.X, 0, t.pos.Z - root.Position.Z)
		if flat.Magnitude > g.MAX - 15 then
			if Toggles.TeleportToEnemies.Value then tp(CFrame.new(t.pos - flat.Unit * 50 + Vector3.new(0, 4, 0))) end
		else
			g.N.EngagePack:FireServer(g.rep:get_server_entity(t.ref))
		end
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
local sm = Tabs.Main:AddLeftGroupbox("Auto Summon", "sparkles")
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
local cl = Tabs.Main:AddRightGroupbox("Auto Claim", "gift")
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
