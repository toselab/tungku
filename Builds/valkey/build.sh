#!/bin/sh
VERSION=9.2.2
URL=https://github.com/valkey-io/valkey/archive/refs/tags/$VERSION.tar.gz
SHA256=3f9c5968701a17f16497f77396e2d1ea658c65533a455a0584d7d93fb6c072c8
TEST_PORT=16380
BUILD=2

. "$(dirname "$0")/../common.sh"

source_archive=$(fetch "$URL" "valkey-$VERSION.tar.gz" "$SHA256")
src=$WORK/src/valkey
stage=$WORK/stage/valkey-$VERSION
rm -rf "$src" "$stage" "$WORK/prefix/valkey"
mkdir -p "$src" "$stage/LICENSES"
tar -xf "$source_archive" -C "$src"
cd "$src/valkey-$VERSION"
step valkey-make make -j"$JOBS"
step valkey-install make PREFIX="$WORK/prefix/valkey" install
cp -R "$WORK/prefix/valkey/bin" "$stage/"
cp COPYING "$stage/LICENSES/valkey"
cp deps/libvalkey/COPYING "$stage/LICENSES/libvalkey"
cp deps/lua/COPYRIGHT "$stage/LICENSES/lua"
cp deps/hdr_histogram/LICENSE.txt "$stage/LICENSES/hdr_histogram"
cp deps/hdr_histogram/COPYING.txt "$stage/LICENSES/hdr_histogram-cc0"
cp deps/fpconv/LICENSE.txt "$stage/LICENSES/fpconv"
cp deps/lz4/LICENSE "$stage/LICENSES/lz4"
sed -n '/Copyright/,/\*\//p' deps/linenoise/linenoise.h >"$stage/LICENSES/linenoise"
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "valkey", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "deploymentTarget": "$MACOSX_DEPLOYMENT_TARGET", "sdk": "$(xcrun --show-sdk-version)"}
JSON
gate "$stage"
sign "$stage"
pack valkey "$VERSION" BSD-3-Clause

run="$WORK/test run valkey"
rm -rf "$WORK/test run valkey"
mkdir -p "$run"
tar -xf "$OUT/valkey-$VERSION-arm64.tar.gz" -C "$run"
mv "$WORK/prefix/valkey" "$WORK/prefix/valkey.moved"
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is in use"
  exit 1
fi
"$run/valkey-$VERSION/bin/valkey-server" --port $TEST_PORT --bind 127.0.0.1 --dir "$run" --save "" \
  >"$WORK/logs/valkey-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
cli="$run/valkey-$VERSION/bin/valkey-cli"
tries=0
until [ "$("$cli" -p $TEST_PORT PING 2>/dev/null)" = PONG ]; do
  tries=$((tries + 1))
  [ $tries -lt 50 ] || { echo "FAIL test: no PONG"; exit 1; }
  sleep 0.1
done
"$cli" -p $TEST_PORT SET build:key "hello" >/dev/null
[ "$("$cli" -p $TEST_PORT GET build:key)" = hello ] || { echo "FAIL test: GET"; exit 1; }
kill $pid
wait $pid 2>/dev/null || true
trap - EXIT
rm -rf "$WORK/test run valkey" "$WORK/prefix/valkey.moved"
echo "ok   test (PING, SET, GET from a path with a space, build prefix moved away)"
cat "$OUT/valkey-$VERSION.json"
