#!/bin/sh
VERSION=0.17.0
URL=https://github.com/sosedoff/pgweb/releases/download/v$VERSION/pgweb_darwin_arm64.zip
SHA256=508bc6f173355503a8d98b263120e1297f7e34be3b482647098d08569a30455a
LICENCE_URL=https://raw.githubusercontent.com/sosedoff/pgweb/v$VERSION/LICENSE
LICENCE_SHA256=8a7dc00e7429bef17f4bd30ceb4c9ba4766da5b29f5a396d14d87a8aefdf7360
TEST_PORT=16407

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "pgweb-$VERSION-darwin-arm64.zip" "$SHA256")
licence=$(fetch "$LICENCE_URL" "pgweb-$VERSION-LICENSE" "$LICENCE_SHA256")
src=$WORK/src/pgweb
stage=$WORK/stage/pgweb-$VERSION
rm -rf "$src" "$stage"
mkdir -p "$src" "$stage/bin" "$stage/LICENSES"
unzip -q "$release" -d "$src"
cp "$src/pgweb_darwin_arm64" "$stage/bin/pgweb"
cp "$licence" "$stage/LICENSES/pgweb"
program=$stage/bin/pgweb
[ "$(lipo -archs "$program")" = arm64 ] || { echo "FAIL not an arm64 program"; exit 1; }
bad=$(otool -L "$program" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)
[ -z "$bad" ] || { echo "FAIL links $bad"; exit 1; }
codesign --verify --strict "$program" || { echo "FAIL signature"; exit 1; }
minos=$(vtool -show-build "$program" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "pgweb", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "minos": "$minos"}
JSON
echo "ok   checked (arm64, system libraries only, signature valid, minos $minos)"
PARTS=$(
  part "$URL" "$release" '"into": "bin", "only": ["pgweb_darwin_arm64"]'
  part "$LICENCE_URL" "$licence" '"into": "LICENSES", "name": "pgweb"'
)
MOVES='"bin/pgweb_darwin_arm64": "bin/pgweb"'
pack pgweb "$VERSION" MIT

run="$WORK/test run pgweb"
rm -rf "$run"
mkdir -p "$run"
tar -xf "$OUT/pgweb-$VERSION-arm64.tar.gz" -C "$run"
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is in use"
  exit 1
fi
"$run/pgweb-$VERSION/bin/pgweb" --sessions --skip-open --no-ssh --bind 127.0.0.1 --listen $TEST_PORT \
  --bookmarks-dir "$run/bookmarks" --queries-dir "$run/queries" >"$WORK/logs/pgweb-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
tries=0
until /usr/bin/nc -z 127.0.0.1 $TEST_PORT 2>/dev/null; do
  tries=$((tries + 1))
  [ $tries -lt 50 ] || { echo "FAIL test: no listener"; exit 1; }
  sleep 0.1
done
said=$(curl -sS "http://127.0.0.1:$TEST_PORT/api/info")
kill $pid
wait $pid 2>/dev/null || true
trap - EXIT
rm -rf "$run"
[ ! -e "$HOME/.pgweb" ] || { echo "FAIL test: it wrote $HOME/.pgweb"; exit 1; }
case $said in
*"\"version\":\"$VERSION\""*) echo "ok   test (the page's API answers with version $VERSION from a path with a space; no folder in the home)" ;;
*) echo "FAIL test: $said"; exit 1 ;;
esac
cat "$OUT/pgweb-$VERSION.json"
