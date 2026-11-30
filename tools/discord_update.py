"""Posts each commit of a push to Discord as an update-log embed: the subject is the title, the rest of the message is the body (nothing cut short).
Used by .github/workflows/discord.yml. Env: WEBHOOK (secret), COMMITS (github.event.commits as JSON). `--dry` prints the payloads instead of sending."""
import json, os, sys, time, urllib.request

dry = "--dry" in sys.argv
webhook = os.environ.get("WEBHOOK", "")
commits = json.loads(os.environ.get("COMMITS", "[]"))
if not webhook and not dry:
    print("DISCORD_WEBHOOK_URL secret is not set; nothing to send")
    sys.exit(0)

def body_of(message):
    lines = message.split("\n")[1:]
    lines = [l for l in lines if not l.lower().startswith("co-authored-by:")]
    return "\n".join(lines).strip()

for c in commits[:10]:
    subject = c["message"].split("\n")[0]
    embed = {
        "author": {"name": "Zeno Hub update"},
        "title": subject[:256],
        "url": c.get("url", ""),
        "description": body_of(c["message"])[:3800],
        "color": 0x5865F2,
        "footer": {"text": f'{c["id"][:7]} · {c.get("author", {}).get("name", "")}'},
        "timestamp": c.get("timestamp", ""),
    }
    payload = {"username": "Zeno Hub", "embeds": [embed]}
    if dry:
        print(json.dumps(payload, indent=1, ensure_ascii=False))
        continue
    req = urllib.request.Request(webhook, data=json.dumps(payload).encode(), headers={"Content-Type": "application/json", "User-Agent": "zeno-hub-updates"})
    urllib.request.urlopen(req, timeout=20).read()
    time.sleep(1)
