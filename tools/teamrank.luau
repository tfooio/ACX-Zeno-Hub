-- Team ranker (dev tool, run in the executor: execute-file or loadstring(readfile("AnimeChampionsX/teamrank.luau"))()).
-- Ranks every team of owned champions with the game's OWN stat formulas (StatResolver) and each unit's real actions (ActionDefs: damage/heal multipliers, cooldowns).
-- It is an ESTIMATE of sustained single-target damage and staying power, to shortlist teams; real raids decide (see docs/features/team-bench.md).
-- Options (set before running): getgenv().ACXRank = { slots = 4, healer = true, level = nil, stars = nil, top = 8 }
--   level / stars: "what if every champion were at this level / star count" (compare units fairly at endgame); nil = their real values.
-- Model per unit (all from the game's data, checked live 2026-11-30):
--   basic dps   = basicPower * basicMultiplier / basicCooldown
--   ability dps = abilityPower * ABILITY_POWER_MULT * abilityMultiplier / abilityCooldown, and the ability's cast time is taken away from basic attacks
--   heal / s    = abilityPower * ABILITY_POWER_MULT * healMultiplier / abilityCooldown
--   team score  = total dps * (total hp + 30 * heal per second)      (damage throughput times what keeps the team alive for a fight of ~30 s)
-- Not modelled: area damage, buffs and passives, enemy elements/weaknesses, movement, targeting. Use the result as a shortlist.
local RS = game:GetService("ReplicatedStorage")
local Fusion = require(RS.Packages.Fusion)
local CDS = require(RS.Client.services.ClientDataService)
local SR = require(RS.Shared.StatResolver)
local LC = require(RS.Config.LevelConfig)
local CD = require(RS.Shared.CharacterDefs)
local AD = require(RS.Shared.ActionDefs)
local CR = require(RS.Shared.ChampionRules)
local CombatConfig = require(RS.Config.CombatConfig)

local opt = getgenv().ACXRank or {}
local store = CDS.GetStore()
local champs = store:get("Champions") or {}
local team = store:get("EquippedChampions") or {}
local slots = opt.slots or math.max(#team, 3)
local needHealer = opt.healer ~= false
local top = opt.top or 8
local mods = Fusion.peek(CDS.Fusion.ChampionModifiers) or {}

local function effectSum(def, kind)
	local total = 0
	for _, e in def.targetEffects or {} do
		if e.type == kind and e.params and e.params.multiplier then total += e.params.multiplier end
	end
	return total
end

-- one entry per champion id: the strongest copy (a team cannot hold two copies of most champions)
local units = {}
for uid, c in champs do
	local d = CD.get(c.id)
	local level = opt.level or LC.resolve(c).level
	local stars = opt.stars or c.stars or 0
	local s = SR.resolve(c.id, { level = level, modifiers = mods[uid], stars = stars, shiny = c.shiny })
	local basic, ability
	for _, a in d.actions or {} do
		local def = AD.get(a)
		if def.actionType == "basic" and not basic then basic = def elseif def.actionType == "ability" and not ability then ability = def end
	end
	local dps, hps = 0, 0
	local abilityPower = s.abilityPower * CombatConfig.ABILITY_POWER_MULT
	local basicShare = 1
	if ability then
		local cd = math.max(ability.cooldown or 1, 0.5)
		dps += abilityPower * effectSum(ability, "damage") / cd
		hps += abilityPower * effectSum(ability, "heal") / cd
		basicShare = math.max(0, 1 - (ability.castTime or 0) / cd)
	end
	if basic then dps += s.basicPower * effectSum(basic, "damage") / math.max(basic.cooldown or 1, 0.2) * basicShare end
	local u = { uid = uid, id = c.id, name = d.displayName or c.id, class = d.class, element = d.element, rarity = tostring(d.rarity), level = level, stars = stars,
		hp = s.maxHealth, dps = dps, hps = hps }
	if not units[c.id] or u.dps + u.hp / 10 > units[c.id].dps + units[c.id].hp / 10 then units[c.id] = u end
end
local list = {}
for _, u in units do list[#list + 1] = u end
table.sort(list, function(a, b) return a.dps > b.dps end)

local function score(members)
	local dps, hp, hps, healers = 0, 0, 0, 0
	for _, u in members do dps += u.dps hp += u.hp hps += u.hps if u.class == "Support" then healers += 1 end end
	return dps * (hp + 30 * hps), dps, hp, hps, healers
end

local best = {}
local function consider(members)
	local uids = {}
	for _, u in members do uids[#uids + 1] = u.uid end
	if CR.teamBlock(champs, uids) then return end
	local sc, dps, hp, hps, healers = score(members)
	if needHealer and healers == 0 then return end
	best[#best + 1] = { score = sc, dps = dps, hp = hp, hps = hps, members = table.clone(members) }
end
local function combos(start, picked)
	if #picked == slots then consider(picked) return end
	for i = start, #list do
		picked[#picked + 1] = list[i]
		combos(i + 1, picked)
		picked[#picked] = nil
	end
end
combos(1, {})
table.sort(best, function(a, b) return a.score > b.score end)

print(("TEAMRANK %d champions (one per id), %d slots, healer %s, level %s, stars %s"):format(#list, slots, tostring(needHealer), tostring(opt.level or "real"), tostring(opt.stars or "real")))
print("TEAMRANK units by dps:")
for i, u in list do
	if i > 14 then break end
	print(("TEAMRANK  %-22s %-8s %-9s %-8s L%d*%d hp %5d dps %6.1f heal/s %5.1f"):format(u.name, u.class, tostring(u.element), u.rarity, u.level, u.stars, u.hp, u.dps, u.hps))
end
local mine = {}
for _, uid in team do for _, u in list do if u.uid == uid or (champs[uid] and u.id == champs[uid].id) then mine[#mine + 1] = u break end end end
local curScore, cDps, cHp, cHps = score(mine)
print(("TEAMRANK your team: dps %.1f hp %d heal/s %.1f score %.0f"):format(cDps, cHp, cHps, curScore))
for i = 1, math.min(top, #best) do
	local b = best[i]
	local names = {}
	for _, u in b.members do names[#names + 1] = u.name end
	print(("TEAMRANK #%d score %.0f (%.0f%% of yours) dps %.1f hp %d heal/s %.1f: %s"):format(i, b.score, curScore > 0 and b.score / curScore * 100 or 0, b.dps, b.hp, b.hps, table.concat(names, ", ")))
end
return #best
