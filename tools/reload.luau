-- dev helper: unload the running hub and load the synced copy (run on the TEST client only)
if getgenv().ACXUnload then getgenv().ACXUnload() end
task.wait(1.5)
loadstring(readfile("AnimeChampionsX/acx.luau"))()
