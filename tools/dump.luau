-- Decompiles every client-visible script to workspace/AnimeChampionsX/dump_update1/<FullName>.lua (+ _index.txt, _progress.txt). Runs in the background.
local root = "AnimeChampionsX/dump_update1"
if not isfolder(root) then makefolder(root) end
local list = {}
for _, svc in { "ReplicatedStorage", "StarterPlayer", "StarterGui", "ReplicatedFirst" } do -- game code only (the map holds tens of thousands of tiny scripts)
	for _, d in game:GetService(svc):GetDescendants() do
		if d:IsA("LuaSourceContainer") then list[#list + 1] = d end
	end
end
task.spawn(function()
	local idx, n, fail = {}, 0, 0
	for i, s in list do
		local name = s:GetFullName():gsub("[^%w%._%-]", "_")
		local ok, src = pcall(decompile, s)
		if ok and type(src) == "string" then
			pcall(writefile, root .. "/" .. name .. ".lua", src)
			n += 1
			idx[#idx + 1] = ("%s\t%d"):format(name, #src)
		else
			fail += 1
		end
		if i % 50 == 0 then
			pcall(writefile, root .. "/_progress.txt", ("%d/%d ok=%d fail=%d"):format(i, #list, n, fail))
			task.wait()
		end
	end
	pcall(writefile, root .. "/_index.txt", table.concat(idx, "\n"))
	pcall(writefile, root .. "/_progress.txt", ("DONE %d ok=%d fail=%d"):format(#list, n, fail))
end)
