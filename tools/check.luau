-- Compile check for acx.luau and tools/*.luau (syntax only; nothing runs). From the repo root: lune run tools/check
-- Exit code 1 when a file does not compile. tools/sync.ps1 runs it first, so a broken file never reaches the executor copy.
local fs = require("@lune/fs")
local luau = require("@lune/luau")
local process = require("@lune/process")

local files = { "acx.luau" }
for _, name in fs.readDir("tools") do
	if name:match("%.luau$") and name ~= "check.luau" then table.insert(files, "tools/" .. name) end
end

local bad = 0
for _, path in files do
	local ok, err = pcall(luau.compile, fs.readFile(path), { optimizationLevel = 0 }) -- the executor compiles without register reuse: a file that passes at the default level can still fail there with "Out of local registers" (2026-11-30)
	if not ok then
		bad += 1
		print("FAIL " .. path .. ": " .. tostring(err))
	end
end
print(("%d files checked, %d failed"):format(#files, bad))
process.exit(bad == 0 and 0 or 1)
