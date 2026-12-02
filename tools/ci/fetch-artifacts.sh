#!/bin/bash
set -e
TOK=$(printf 'protocol=https\nhost=github.com\n\n' | git credential fill 2>/dev/null | sed -n 's/^password=//p')
OWNER=Mobius-W; REPO=rk3399-mid-romtools; RUN=42769330497
BASE=/Volumes/HDD/WorkBuddy/HomeDev/rk3399-mid-backup
ST="queued"
for i in $(seq 1 90); do
  ST=$(curl -s -u "x-access-token:$TOK" "https://api.github.com/repos/$OWNER/$REPO/actions/runs/$RUN" | python3 -c "import sys,json;print(json.load(sys.stdin).get('status','?'))")
  echo "[poll $i] run status = $ST"
  if [ "$ST" = "completed" ] || [ "$ST" = "failure" ] || [ "$ST" = "cancelled" ]; then break; fi
  sleep 20
done
if [ "$ST" != "completed" ]; then echo "RUN NOT COMPLETED: $ST"; exit 2; fi
echo "=== jobs ==="
curl -s -u "x-access-token:$TOK" "https://api.github.com/repos/$OWNER/$REPO/actions/runs/$RUN/jobs" | python3 -c "import sys,json;[print(j['name'],'=>',j['conclusion']) for j in json.load(sys.stdin)['jobs']]"
echo "=== artifacts ==="
ARTS=$(curl -s -u "x-access-token:$TOK" "https://api.github.com/repos/$OWNER/$REPO/actions/runs/$RUN/artifacts")
echo "$ARTS" | python3 -c "import sys,json;[print(a['name'],a['id'],a.get('archive_download_url','')) for a in json.load(sys.stdin)['artifacts']]"
mkdir -p "$BASE/tools/debugfs-macos" "$BASE/tools/su-aarch64"
for AID in $(echo "$ARTS" | python3 -c "import sys,json;[print(a['id']) for a in json.load(sys.stdin)['artifacts']]"); do
  URL=$(echo "$ARTS" | python3 -c "import sys,json;print([a['archive_download_url'] for a in json.load(sys.stdin)['artifacts'] if a['id']==$AID][0])")
  curl -sL -u "x-access-token:$TOK" -H "Accept: application/vnd.github+json" "$URL" -o /tmp/art_$AID.zip
  echo "downloaded artifact $AID -> /tmp/art_$AID.zip size=$(stat -f %z /tmp/art_$AID.zip)"
  unzip -o -q /tmp/art_$AID.zip -d /tmp/art_$AID
done
# 处理 debugfs tarball
if [ -f /tmp/art_*/debugfs-macos.tar.gz ]; then
  tar xzf /tmp/art_*/debugfs-macos.tar.gz -C "$BASE/tools/debugfs-macos"
  echo "debugfs extracted"
fi
# 处理 su 二进制
if [ -f /tmp/art_*/su ]; then
  cp /tmp/art_*/su "$BASE/tools/su-aarch64/su"
  chmod +x "$BASE/tools/su-aarch64/su"
  echo "su copied"
fi
echo "=== 校验 ==="
"$BASE/tools/debugfs-macos/debugfs" -h 2>&1 | head -1 || echo "debugfs run FAILED"
file "$BASE/tools/su-aarch64/su" 2>/dev/null || echo "su file check skipped"
echo "DONE"
