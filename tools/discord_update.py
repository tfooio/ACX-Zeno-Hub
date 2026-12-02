"""Posts ONE update-log embed per push to Discord: every commit subject of the push as a bullet (not one message per commit).
Used by .github/workflows/discord.yml. Env: WEBHOOK (secret), COMMITS (github.event.commits as JSON). `--dry` prints the payload instead of sending."""
import json, os, sys, urllib.request

dry = "--dry" in sys.argv
webhook = os.environ.get("WEBHOOK", "")
commits = json.loads(os.environ.get("COMMITS", "[]"))
if not commits:
    print("no commits in this push; nothing to send")
    sys.exit(0)
if not webhook and not dry:
    print("DISCORD_WEBHOOK_URL secret is not set; nothing to send")
    sys.exit(0)

LIMIT = 3800  # Discord allows 4096 characters in an embed description
lines, used = [], 0
for i, c in enumerate(commits):
    line = "• " + c["message"].split("\n")[0].strip()
    if used + len(line) + 1 > LIMIT:
        lines.append(f"…and {len(commits) - i} more")
        break
    lines.append(line)
    used += len(line) + 1

last = commits[-1]
embed = {
    "author": {"name": "Zeno Hub update"},
    "title": f'{len(commits)} change{"s" if len(commits) != 1 else ""}' if len(commits) > 1 else commits[0]["message"].split("\n")[0][:256],
    "url": last.get("url", ""),
    "description": "\n".join(lines) if len(commits) > 1 else (commits[0]["message"].split("\n", 1) + [""])[1].strip()[:LIMIT],
    "color": 0x5865F2,
    "footer": {"text": f'{last["id"][:7]} · {last.get("author", {}).get("name", "")}'},
    "timestamp": last.get("timestamp", ""),
}
payload = {"username": "Zeno Hub", "embeds": [embed]}
if dry:
    print(json.dumps(payload, indent=1, ensure_ascii=False))
    sys.exit(0)
req = urllib.request.Request(webhook, data=json.dumps(payload).encode(), headers={"Content-Type": "application/json", "User-Agent": "zeno-hub-updates"})
urllib.request.urlopen(req, timeout=20).read()
