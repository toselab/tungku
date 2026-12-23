#!/bin/sh
VERSION=1.0.7
URL=https://github.com/rustfs/rustfs/releases/download/$VERSION/rustfs-macos-aarch64-v$VERSION.zip
SHA256=4b8c7cf06c9b1c640bf48efdb92f0ab6857cac2836f591f3642c81d2d2f0813f
LICENCE_URL=https://raw.githubusercontent.com/rustfs/rustfs/$VERSION/LICENSE
LICENCE_SHA256=8ef87773cd6df917c9cf75bdb3075d92b78ad4cdf8e51d6c98030292442524d8
TEST_PORT=16705
TEST_KEYS=recipetestkey:recipetestsecret

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "rustfs-macos-aarch64-v$VERSION.zip" "$SHA256")
licence=$(fetch "$LICENCE_URL" "rustfs-$VERSION-LICENSE" "$LICENCE_SHA256")
src=$WORK/src/rustfs
stage=$WORK/stage/rustfs-$VERSION
rm -rf "$src" "$stage"
mkdir -p "$src" "$stage/bin" "$stage/LICENSES"
unzip -q "$release" -d "$src"
cp "$src/rustfs" "$stage/bin/rustfs"
cp "$licence" "$stage/LICENSES/rustfs"
program=$stage/bin/rustfs
[ "$(lipo -archs "$program")" = arm64 ] || { echo "FAIL not an arm64 program"; exit 1; }
bad=$(otool -L "$program" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)
[ -z "$bad" ] || { echo "FAIL links $bad"; exit 1; }
codesign --verify --strict "$program" || { echo "FAIL signature"; exit 1; }
signer=$(codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}')
signer=${signer:-not signed}
minos=$(vtool -show-build "$program" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "rustfs", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked (arm64, system libraries only, signed by: $signer, minos $minos)"
PARTS=$(
  part "$URL" "$release" '"into": "bin", "only": ["rustfs"]'
  part "$LICENCE_URL" "$licence" '"into": "LICENSES", "name": "rustfs"'
)
pack rustfs "$VERSION" Apache-2.0

run="$WORK/test run rustfs"
rm -rf "$run"
mkdir -p "$run/data"
tar -xf "$OUT/rustfs-$VERSION-arm64.tar.gz" -C "$run"
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is in use"
  exit 1
fi
cd "$run"
RUSTFS_CONSOLE_ENABLE=false RUSTFS_CHECK_UPDATE=false "$run/rustfs-$VERSION/bin/rustfs" server \
  --address 127.0.0.1:$TEST_PORT --access-key "${TEST_KEYS%:*}" --secret-key "${TEST_KEYS#*:}" data \
  >"$WORK/logs/rustfs-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
cd "$WORK"
tries=0
until curl -fs -o /dev/null "http://127.0.0.1:$TEST_PORT/health/ready"; do
  tries=$((tries + 1))
  [ $tries -lt 300 ] || { echo "FAIL test: no answer"; exit 1; }
  sleep 0.1
done
signed=$(curl -s -o /dev/null -w '%{http_code}' --aws-sigv4 aws:amz:us-east-1:s3 --user "$TEST_KEYS" "http://127.0.0.1:$TEST_PORT/")
unsigned=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$TEST_PORT/")
[ "$signed $unsigned" = "200 403" ] || { echo "FAIL test: bucket list answers $signed with the keys, $unsigned without"; exit 1; }
listening=$(lsof -nP -a -p $pid -iTCP -sTCP:LISTEN | awk 'NR > 1 {print $9}' | sort -u | tr '\n' ' ')
[ "$listening" = "127.0.0.1:$TEST_PORT " ] || { echo "FAIL test: listens on $listening"; exit 1; }
kill $pid
wait $pid 2>/dev/null || true
trap - EXIT
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is still in use"
  exit 1
fi
rm -rf "$run"
echo "ok   test (it reports ready and the bucket list needs the keys, on 127.0.0.1 only, from a path with a space; port free after the stop)"
cat "$OUT/rustfs-$VERSION.json"
