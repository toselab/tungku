#!/bin/sh
VERSION=30.2
URL=https://dl.typesense.org/releases/$VERSION/typesense-server-$VERSION-darwin-arm64.tar.gz
SHA256=7d8d6d0c33930ad20ea23dd184250547b16615944be891b2078e8a075152fa7e
LICENCE_URL=https://raw.githubusercontent.com/typesense/typesense/v$VERSION/LICENSE.txt
LICENCE_SHA256=8b1ba204bb69a0ade2bfcf65ef294a920f6bb361b317dba43c7ef29d96332b9b
TEST_PORT=16702
TEST_PEERING_PORT=16703

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "typesense-server-$VERSION-darwin-arm64.tar.gz" "$SHA256")
licence=$(fetch "$LICENCE_URL" "typesense-$VERSION-LICENSE.txt" "$LICENCE_SHA256")
src=$WORK/src/typesense
stage=$WORK/stage/typesense-$VERSION
rm -rf "$src" "$stage"
mkdir -p "$src" "$stage/bin" "$stage/LICENSES"
tar -xf "$release" -C "$src"
[ "$(md5 -q "$src/typesense-server")" = "$(cat "$src/typesense-server.md5.txt")" ] ||
  { echo "FAIL the program does not match the maker's MD5"; exit 1; }
cp "$src/typesense-server" "$stage/bin/typesense-server"
cp "$licence" "$stage/LICENSES/typesense"
program=$stage/bin/typesense-server
[ "$(lipo -archs "$program")" = arm64 ] || { echo "FAIL not an arm64 program"; exit 1; }
bad=$(otool -L "$program" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)
[ -z "$bad" ] || { echo "FAIL links $bad"; exit 1; }
codesign --verify --strict "$program" || { echo "FAIL signature"; exit 1; }
signer=$(codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}')
signer=${signer:-not signed}
minos=$(vtool -show-build "$program" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "typesense", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked (arm64, system libraries only, signed by: $signer, minos $minos)"
PARTS=$(
  part "$URL" "$release" '"into": "bin", "only": ["typesense-server"]'
  part "$LICENCE_URL" "$licence" '"into": "LICENSES", "name": "typesense"'
)
pack typesense "$VERSION" GPL-3.0

run="$WORK/test run typesense"
rm -rf "$run"
mkdir -p "$run/data"
tar -xf "$OUT/typesense-$VERSION-arm64.tar.gz" -C "$run"
for port in $TEST_PORT $TEST_PEERING_PORT; do
  if lsof -nP -iTCP:$port -sTCP:LISTEN >/dev/null; then
    echo "FAIL test: port $port is in use"
    exit 1
  fi
done
"$run/typesense-$VERSION/bin/typesense-server" --data-dir "$run/data" --api-key only-for-the-test-of-this-recipe \
  --api-address 127.0.0.1 --api-port $TEST_PORT --peering-address 127.0.0.1 --peering-port $TEST_PEERING_PORT \
  >"$WORK/logs/typesense-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
tries=0
until curl -fs "http://127.0.0.1:$TEST_PORT/health" | grep -q '"ok":true'; do
  tries=$((tries + 1))
  [ $tries -lt 300 ] || { echo "FAIL test: no answer"; exit 1; }
  sleep 0.1
done
listening=$(lsof -nP -a -p $pid -iTCP -sTCP:LISTEN | awk 'NR > 1 {print $9}' | sort -u | tr '\n' ' ')
[ "$listening" = "127.0.0.1:$TEST_PORT 127.0.0.1:$TEST_PEERING_PORT " ] ||
  { echo "FAIL test: listens on $listening"; exit 1; }
kill $pid
wait $pid 2>/dev/null || true
trap - EXIT
for port in $TEST_PORT $TEST_PEERING_PORT; do
  if lsof -nP -iTCP:$port -sTCP:LISTEN >/dev/null; then
    echo "FAIL test: port $port is still in use"
    exit 1
  fi
done
rm -rf "$run"
echo "ok   test (health answers on 127.0.0.1 only, from a path with a space; both ports free after the stop)"
cat "$OUT/typesense-$VERSION.json"
