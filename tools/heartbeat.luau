-- Dev heartbeat: every 5 s writes "unixtime|PlaceVersion|PlaceId|JobId|place name" to workspace/AnimeChampionsX/status.txt.
-- A watcher outside Roblox reads it to notice the release (place name loses [COUNTDOWN] / version changes) or a dead client.
if game.GameId ~= 10778033190 then return end -- Anime Champions X only
local g = getgenv()
g.ACXHeartbeat = (g.ACXHeartbeat or 0) + 1 -- re-running replaces the old loop
local me = g.ACXHeartbeat
if not isfolder("AnimeChampionsX") then makefolder("AnimeChampionsX") end
-- Event log (events.txt): dev announcements, every server-to-client remote (minus noisy ones), attribute changes and new
-- top-level objects, so new drops/events are visible even though chat history is not kept anywhere.
for _, c in g.ACXEventConns or {} do pcall(c.Disconnect, c) end
g.ACXEventConns = {}
task.spawn(pcall, function()
	local RS, HS = game:GetService("ReplicatedStorage"), game:GetService("HttpService")
	local who = game:GetService("Players").LocalPlayer.Name
	-- only remotes that can announce drops/events/rewards; combat and replication remotes fire many times a second
	local WANTED = { "Broadcast", "Reward", "Gift", "Code", "Announce", "Event", "Drop", "Quest", "Banner", "Store", "Season", "Daily", "Milestone", "Merchant", "Countdown", "Lobby_Notice", "Summon" }
	local function wanted(name)
		for _, w in WANTED do if name:find(w) then return true end end
		return false
	end
	local written = 0
	pcall(appendfile, "AnimeChampionsX/events.txt", ("%s | %s | INSTANCE place=%s job=%s players=%d\n"):format(os.date("%H:%M:%S"), who, game.PlaceId, game.JobId, #game:GetService("Players"):GetPlayers()))
	local function log(...)
		if written > 500000 then return end -- hard cap per run so the log can never fill the disk
		local line = ("%s | %s | %s\n"):format(os.date("%H:%M:%S"), who, table.concat({ ... }, " "))
		written += #line
		pcall(appendfile, "AnimeChampionsX/events.txt", line)
	end
	local function show(v)
		local ok, js = pcall(HS.JSONEncode, HS, v)
		return (ok and js or tostring(v)):sub(1, 300)
	end
	local function hold(c) table.insert(g.ACXEventConns, c) end
	local function hookRemote(r)
		if r:IsA("RemoteEvent") and wanted(r.Name) then
			hold(r.OnClientEvent:Connect(function(...) log("remote", r.Name, show(table.pack(...))) end))
		end
	end
	-- outgoing calls the game itself makes for lobbies/raids/results (written to the file, so they survive a teleport)
	if hookmetamethod and not g.ACXSpyHooked then
		g.ACXSpyHooked = true
		local old
		old = hookmetamethod(game, "__namecall", function(self, ...)
			local method = getnamecallmethod()
			if (method == "FireServer" or method == "InvokeServer") and typeof(self) == "Instance" and not checkcaller() then
				local n = self.Name
				if n:find("^Lobby_") or n:find("^Raid_") or n:find("^MatchResults_") or n == "OpenChest" then log("OUT", n, show(table.pack(...))) end
			end
			return old(self, ...)
		end)
	end
	local Network = RS:WaitForChild("Network", 30)
	for _, r in Network:GetChildren() do hookRemote(r) end
	hold(Network.ChildAdded:Connect(function(r) log("NEW remote", r.ClassName, r.Name) hookRemote(r) end))
	hold(RS.ChildAdded:Connect(function(c) log("NEW in ReplicatedStorage", c.ClassName, c.Name) end))
	hold(workspace.AttributeChanged:Connect(function(a) log("workspace attr", a, show(workspace:GetAttribute(a))) end))
	local lp = game:GetService("Players").LocalPlayer
	hold(lp.AttributeChanged:Connect(function(a)
		if a ~= "InvasionShards" then log("player attr", a, show(lp:GetAttribute(a))) end -- shards change constantly while farming
	end))
end)
local name, lastName = "?", 0
task.spawn(function()
	while g.ACXHeartbeat == me do
		if os.clock() - lastName > 30 then -- the name comes from the web, so refresh it only every 30 s
			lastName = os.clock()
			local ok, info = pcall(game:GetService("MarketplaceService").GetProductInfo, game:GetService("MarketplaceService"), game.PlaceId)
			if ok and info then name = info.Name end
		end
		pcall(writefile, "AnimeChampionsX/status.txt", ("%d|%d|%d|%s|%s"):format(os.time(), game.PlaceVersion, game.PlaceId, game.JobId, name))
		task.wait(5)
	end
end)
-- dev: raid state sampler (tools/raidlog.luau) runs by itself inside raid instances, so it survives the teleports
if game.PlaceId == 79755351995296 and isfile("AnimeChampionsX/raidlog.luau") then
	task.spawn(function()
		task.wait(8)
		local f = loadstring(readfile("AnimeChampionsX/raidlog.luau"))
		if f then pcall(f) end
	end)
end
