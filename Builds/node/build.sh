#!/bin/sh
case ${1:-26} in
26) VERSION=26.15.1 SHA256=6c0bb15defe2f5ce840456c1fbb47a9e53a5783ae6a6da0014b73bb81f0d2d20 ;;
24) VERSION=24.24.0 SHA256=b44dda7ea8b483f634fc68905757ce3f75f20a52467d748a12dfc364eb605960 ;;
22) VERSION=22.24.0 SHA256=f9ae3f7a1f6b2824904a30a5c9bb0b9cd9ef0d8fbc1f1c9545adaa5bc8f071b8 ;;
*) echo "usage: build.sh [26|24|22]"; exit 2 ;;
esac
LINE=${VERSION%%.*}
URL=https://nodejs.org/dist/v$VERSION/node-v$VERSION-darwin-arm64.tar.xz

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "node-v$VERSION-darwin-arm64.tar.xz" "$SHA256")
src=$WORK/src/node-$LINE
stage=$WORK/stage/node-$VERSION
rm -rf "$src" "$stage"
mkdir -p "$src"
tar -xf "$release" -C "$src"
mv "$src/node-v$VERSION-darwin-arm64" "$stage"
mkdir -p "$stage/LICENSES"
cp "$stage/LICENSE" "$stage/LICENSES/node"
program=$stage/bin/node
[ "$(lipo -archs "$program")" = arm64 ] || { echo "FAIL not an arm64 program"; exit 1; }
others=$(programs_in "$stage" | grep -v -x "$program" || true)
[ -z "$others" ] || { echo "FAIL more programs than bin/node: $others"; exit 1; }
bad=$(otool -L "$program" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)
[ -z "$bad" ] || { echo "FAIL links $bad"; exit 1; }
codesign --verify --strict "$program" || { echo "FAIL signature"; exit 1; }
signer=$(codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}')
minos=$(vtool -show-build "$program" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "node", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked (arm64, one program, system libraries only, signed by $signer, minos $minos)"
top=node-v$VERSION-darwin-arm64
PARTS=$(
  part "$URL" "$release" '"strip": 1'
  part "$URL" "$release" "\"strip\": 1, \"into\": \"LICENSES\", \"only\": [\"$top/LICENSE\"]"
)
MOVES='"LICENSES/LICENSE": "LICENSES/node"'
pack node "$VERSION" "MIT and others, see LICENSES/node"

run="$WORK/test run node-$LINE"
rm -rf "$run"
mkdir -p "$run"
tar -xf "$OUT/node-$VERSION-arm64.tar.gz" -C "$run"
bin="$run/node-$VERSION/bin"
said=$("$bin/node" -e 'console.log(process.version, process.arch)')
[ "$said" = "v$VERSION arm64" ] || { echo "FAIL test: node says $said"; exit 1; }
npm=$(PATH="$bin:$PATH" npm_config_cache="$run/cache" npm_config_update_notifier=false "$bin/npm" --version)
rm -rf "$run"
case $npm in
[0-9]*.[0-9]*.[0-9]*) echo "ok   test (node $said and npm $npm answer from a path with a space)" ;;
*) echo "FAIL test: npm says $npm"; exit 1 ;;
esac
cat "$OUT/node-$VERSION.json"
