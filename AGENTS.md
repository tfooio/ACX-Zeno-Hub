# Zeno Hub (Anime Champions X)

Roblox script hub for Anime Champions X. Luau + Obsidian UI. Repo: tfooio/ACX-Zeno-Hub (public for now so friends can loadstring it; main must always load).
Single file `acx.luau`; `tools/sync.ps1` mirrors it into the executor workspace (autoexec loads that copy).

## Working rules
- Trunk workflow: small commits straight to `main`. The executor runs the working tree, so branches would swap files under a live test.
- Never guess a remote name or path: if it is not in `docs/game-rules.md`, mark it UNVERIFIED and discover it with the executor tools.
- Verify every feature live (remote-spy / console / screenshot) before calling it done.
- Never commit webhook URLs, tokens or per-account config (`AnimeChampionsX/settings/<UserId>/` lives in the executor workspace only).
- After editing `acx.luau`, run `tools/sync.ps1` (it runs `lune run tools/check` first and refuses to sync a file that does not compile).

## Locked-in rules (modelled on the Anime Adventures hub, the owner's reference build)
Read `docs/aa-playbook.md` before starting a feature: what the owner likes, how AA is formatted, and the fixes acx.luau needs first.
- **Facts before code.** Find the module, remote and exact args in the client dump (`workspace/AnimeChampionsX/dump`), then probe or record a real call. No guessed paths or arguments. Unknown = UNVERIFIED in `docs/game-rules.md` and the feature ships OFF.
- **Errors must be visible.** Loops run as `xpcall(step, debug.traceback)` and failures go to the log file (`AnimeChampionsX/Logs/<name>_<date>.log`), not `warn`. No bare `pcall` that drops its message. A server refusal is logged once, then back off; never hammer a remote.
- **Prove it live, small.** Slice -> sync -> reload on the test client -> read the log for `ERROR` -> trigger the feature -> report what you saw. Two failed fixes on one feature: stop and re-read the game's code instead of trying a third guess.
- **Short UI.** One short sentence per option, details in the tooltip, no dev notes in player text. Priorities are a rank list, not many dropdowns. Anything that spends, sells or is unverified defaults to OFF. Ask before removing options, changing defaults or spending the owner's currency.
- **Test account only.** Never run anything on the owner's play account unless told so in the chat.
- **End of every chat:** update `docs/features/<feature>.md` (Status / Goal / Design / Verified facts / UNVERIFIED / Open questions / Files touched), dated lines in `docs/decisions.md`, then a small commit to `main`.

## Roadmap
1. Core farm: teleport + attack, every in-game automation, target priority (highest HP / lowest HP / nearest)
2. Raid mode + world progression
3. Auto quest (accept, complete) + auto next world
4. Auto-equip best accessories on best units, with stat priority
