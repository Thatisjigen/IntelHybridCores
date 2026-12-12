#!/bin/bash
# Creates the GitHub releases for every vX.Y.Z tag that has none yet, with the notes of that version from CHANGELOG.md
# and the dist/ zip of the tagged commit attached. Asks for a GitHub token (classic with "repo", or fine-grained with
# Contents: Read and write on this repository); the token is read without echo, kept only in this process and sent
# only to api.github.com / uploads.github.com.
#   bash tools/release.sh            all missing releases (the newest is marked "latest")
#   bash tools/release.sh v0.5.0     only that tag
set -euo pipefail
cd "$(dirname "$0")/.."
REPO=rodgod-rr/IntelHybridCores; API=https://api.github.com/repos/$REPO
TAGS=${1:-$(git tag -l 'v[0-9]*.[0-9]*.[0-9]*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V)}
LAST=$(git tag -l 'v[0-9]*.[0-9]*.[0-9]*' | grep -E '^v[0-9]+\.[0-9]+\.[0-9]+$' | sort -V | tail -1)
read -rsp "GitHub token: " TOKEN; echo
[ -n "$TOKEN" ] || { echo "sem token"; exit 1; }
H=(-H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28")
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
for t in $TAGS; do
  v=${t#v}
  if [ "$(curl -s -o /dev/null -w '%{http_code}' "${H[@]}" "$API/releases/tags/$t")" = 200 ]; then echo "$t: ja existe"; continue; fi
  z=$(git ls-tree --name-only "$t" dist/ | grep -E "IntelHybridCores-$v-.*\.zip$" | head -1 || true)
  python3 - "$v" "$t" "$LAST" > "$W/body.json" <<'PY'
import json, re, sys
v, t, last = sys.argv[1:]
s = open('CHANGELOG.md').read()
m = re.search(r'^## \[' + re.escape(v) + r'\][^\n]*\n(.*?)(?=^## \[|\Z)', s, re.S | re.M)
notes = (m.group(1).strip() if m else '') + '\n\nInstall: copy `IntelHybridCores.kext` to `EFI/OC/Kexts` and add it to `Kernel → Add` after Lilu (see the README).'
print(json.dumps({'tag_name': t, 'name': 'IntelHybridCores ' + v, 'body': notes, 'make_latest': 'true' if t == last else 'false'}))
PY
  r=$(curl -s "${H[@]}" -X POST "$API/releases" --data-binary @"$W/body.json")
  id=$(printf '%s' "$r" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("id",""))')
  [ -n "$id" ] || { echo "$t: falhou: $(printf '%s' "$r" | head -c 300)"; exit 1; }
  if [ -n "$z" ]; then
    git show "$t:$z" > "$W/a.zip"
    n=$(basename "$z")
    c=$(curl -s -o /dev/null -w '%{http_code}' "${H[@]}" -H "Content-Type: application/zip" --data-binary @"$W/a.zip" \
        "https://uploads.github.com/repos/$REPO/releases/$id/assets?name=$n")
    echo "$t: release criada, anexo $n ($c)"
  else echo "$t: release criada, sem zip em dist/"; fi
done
