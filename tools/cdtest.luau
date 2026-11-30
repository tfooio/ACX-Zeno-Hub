-- Cooldown test (dev): does re-equipping a champion reset its ability cooldown?  Run in the private overworld with the team near enemies (Auto Farm on).
-- Reads the game's own state: a champion's fight entity has Components.ChampionUID = uid and Components.AbilityCooldown = { readyAt = server time }.
-- 1) wait until a team DPS unit X has just used its ability (remaining cooldown > 8 s)
-- 2) Auto Farm off + RetreatUnits (the server ignores team changes while the team fights), swap X out for a spare unit Y, then swap X back in
-- 3) print the remaining cooldown of X before / after and of the spare Y when it joined. Everything is restored (original team, Auto Farm).
local RS = game:GetService("ReplicatedStorage")
local world = require(RS.Shared.ecs.world)
local C = require(RS.Shared.Components)
local N = require(RS.Network)
local CDS = require(RS.Client.services.ClientDataService)
local CD = require(RS.Shared.CharacterDefs)
local store = CDS.GetStore()
local L = getgenv().Library
local function out(...) print("CDTEST", ...) end

local function entOf(uid)
	for e, v in world:query(C.ChampionUID) do if v == uid then return e end end
end
local function remaining(uid)
	local e = entOf(uid)
	if not e then return nil end
	local cd = world:get(e, C.AbilityCooldown)
	if not cd then return 0 end
	return math.max(0, cd.readyAt - workspace:GetServerTimeNow())
end

local champs, orig = store:get("Champions") or {}, table.clone(store:get("EquippedChampions") or {})
local function name(uid) local c = champs[uid] return c and (CD.get(c.id).displayName or c.id) or tostring(uid) end
local function equipped(list) return table.concat(store:get("EquippedChampions") or {}, ",") == table.concat(list, ",") end
local function setTeam(list, seconds)
	local t0 = os.clock()
	while os.clock() - t0 < seconds do
		N.SetEquippedChampions:FireServer(list)
		task.wait(1.5)
		if equipped(list) then return os.clock() - t0 end
	end
end

-- a spare unit that is not on the team and has an ability
local spare
for uid, c in champs do
	if not table.find(orig, uid) and c.id ~= "medical_ninja" then spare = uid break end
end
out("team", (function() local t = {} for _, u in orig do t[#t + 1] = name(u) end return table.concat(t, ", ") end)(), "| spare", name(spare))

-- 1) wait for a unit that has just used its ability
L.Toggles.AutoFarm:SetValue(true)
local target, r0
local t0 = os.clock()
while os.clock() - t0 < 240 and not target do
	task.wait(0.1)
	for _, uid in orig do
		local r = remaining(uid)
		-- caught within ~2 s of the cast (cooldowns here are 18+ s), so ~8 s are still left when the unit is back; a reset then shows as 0
		if r and r > 16 and champs[uid] and CD.get(champs[uid].id).class ~= "Support" then target, r0 = uid, r break end
	end
end
if not target then out("no unit used its ability within 240 s (is the team fighting?)") return end
local usedAt = os.clock()
out("unit", name(target), "just used its ability, remaining", string.format("%.1f", r0))

-- 2) swap out, swap back
L.Toggles.AutoFarm:SetValue(false)
N.RetreatUnits:FireServer()
local team2 = table.clone(orig)
team2[table.find(orig, target)] = spare
local tOut = setTeam(team2, 24)
out("swap out took", tOut and string.format("%.1f", tOut) or "never", "s; X remaining before leaving", string.format("%.1f", r0), "elapsed since use", string.format("%.1f", os.clock() - usedAt))
local rSpare
if tOut then
	for _ = 1, 12 do task.wait(0.25) rSpare = remaining(spare) if rSpare ~= nil then break end end
	out("spare", name(spare), "joined with remaining cooldown", rSpare and string.format("%.1f", rSpare) or "no entity")
end
local tBack = setTeam(orig, 30)
local rAfter
for _ = 1, 16 do task.wait(0.25) rAfter = remaining(target) if rAfter ~= nil then break end end
out("swap back took", tBack and string.format("%.1f", tBack) or "never", "s; elapsed since the ability was used", string.format("%.1f", os.clock() - usedAt))
out("RESULT", name(target), "cooldown remaining: before", string.format("%.1f", r0), "-> after re-equip", rAfter and string.format("%.1f", rAfter) or "no entity", "(expected without a reset:", string.format("%.1f", math.max(0, r0 - (os.clock() - usedAt))) .. ")")
if not equipped(orig) then setTeam(orig, 30) end
out("team restored", tostring(equipped(orig)))
L.Toggles.AutoFarm:SetValue(true)
