# Mirror acx.luau into the executor workspace (readfile cannot reach this folder). autoexec\acx.lua loads that copy.
$src = Split-Path $PSScriptRoot -Parent
# Compile check first: a file that does not compile must never replace the working copy the executor loads (needs lune from rokit; skipped with a warning when missing).
$lune = Get-Command lune -ErrorAction SilentlyContinue
if (-not $lune) { $lune = Get-Item (Join-Path $env:USERPROFILE ".rokit\bin\lune.exe") -ErrorAction SilentlyContinue }
if ($lune) {
	Push-Location $src
	$exe = if ($lune.Source) { $lune.Source } else { $lune.FullName } # Get-Command gives .Source, Get-Item gives .FullName
	& $exe run tools/check
	$bad = $LASTEXITCODE
	Pop-Location
	if ($bad -ne 0) { Write-Error "compile check failed, nothing synced"; exit 1 }
} else {
	Write-Warning "lune not found, compile check skipped"
}
$dst = Join-Path $env:LOCALAPPDATA "Potassium\workspace\AnimeChampionsX"
New-Item -ItemType Directory -Force $dst | Out-Null
Copy-Item (Join-Path $src "acx.luau") $dst -Force
Copy-Item (Join-Path $src "native_ui.luau") $dst -Force
Write-Output "synced to $dst"
Copy-Item (Join-Path $src "tools\heartbeat.luau") $dst -Force
