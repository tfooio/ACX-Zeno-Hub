-- Dev sampler: every 3 s appends team/ability/enemy state to AnimeChampionsX/raidlog_<name>.txt (find out why a raid is lost).
local RS, P = game:GetService("ReplicatedStorage"), game.Players.LocalPlayer
local g = getgenv()
g.ACXRaidLog = (g.ACXRaidLog or 0) + 1
local me_ = g.ACXRaidLog
local world = require(RS.Shared.ecs.world)
local C = require(RS.Shared.Components)
local TU = require(RS.Shared.utils.TeamUtils)
local Packs = require(RS.Shared.combat.Packs)
local Orders = require(RS.Client.services.ClientUnitOrderService)
local Data = require(RS.Client.services.ClientDataService).GetStore()
local file = "AnimeChampionsX/raidlog_" .. P.Name .. ".txt"
if not isfile(file) then writefile(file, "") end -- appendfile does not create the file
task.spawn(function()
	while g.ACXRaidLog == me_ do
		pcall(function()
			local me
			for i, v in world:query(C.Player) do if v == P then me = i end end
			local up, down, hp, en = 0, 0, {}, 0
			for i in world:query(C.CharacterModel):with(C.Team):without(C.Dying) do
				if i ~= me and not TU.areEntitiesHostile(me, i) and Packs.owningPlayer(i) == P then
					if world:has(i, C.KnockedOut) then down += 1 else up += 1 end
					hp[#hp + 1] = tostring(math.floor(world:get(i, C.CurrentHealth) or -1))
				end
			end
			local ehp = 0
			for i in world:query(C.CharacterModel):with(C.Targetable, C.Team):without(C.Sealed) do
				if TU.areEntitiesHostile(me, i) then en += 1 ehp += world:get(i, C.CurrentHealth) or 0 end
			end
			local ab = {}
			for k, id in Data:get("EquippedChampions") or {} do
				local ok, r = pcall(Orders.AbilityReady, id)
				ab[#ab + 1] = r and "R" or "-"
			end
			local root = P.Character and P.Character:FindFirstChild("HumanoidRootPart")
			local st = ""
			for _, d in P.PlayerGui:GetDescendants() do if d:IsA("TextLabel") and d.Name == "StageLabel" then st = d.Text end end
			appendfile(file, ("%s up=%d down=%d hp=[%s] ab=%s en=%d ehp=%d pos=%s %s\n"):format(os.date("%H:%M:%S"), up, down, table.concat(hp, ","), table.concat(ab), en, ehp,
				root and ("%d,%d"):format(root.Position.X, root.Position.Z) or "?", st))
		end)
		task.wait(3)
	end
end)
