#!/bin/sh
VERSION=8.12.2
URL=https://download.redis.io/releases/redis-$VERSION.tar.gz
SHA256=4e8d8d5d9922eff2357a1c091bf1dc88438c3cded5dd1a826b38d0a8dd667c00
TEST_PORT=16400
BUILD=2

. "$(dirname "$0")/../common.sh"

source_archive=$(fetch "$URL" "redis-$VERSION.tar.gz" "$SHA256")
src=$WORK/src/redis
stage=$WORK/stage/redis-$VERSION
rm -rf "$src" "$stage" "$WORK/prefix/redis"
mkdir -p "$src" "$stage/LICENSES"
tar -xf "$source_archive" -C "$src"
cd "$src/redis-$VERSION"
step redis-make make -j"$JOBS" build redis
step redis-install make install redis PREFIX="$WORK/prefix/redis" SKIP_BUILD=1
cp -R "$WORK/prefix/redis/bin" "$stage/"
cp LICENSE.txt "$stage/LICENSES/redis"
cp REDISCONTRIBUTIONS.txt "$stage/LICENSES/redis-contributions"
cp deps/hiredis/COPYING "$stage/LICENSES/hiredis"
cp deps/lua/COPYRIGHT "$stage/LICENSES/lua"
cp deps/hdr_histogram/LICENSE.txt "$stage/LICENSES/hdr_histogram"
cp deps/hdr_histogram/COPYING.txt "$stage/LICENSES/hdr_histogram-cc0"
cp deps/fpconv/LICENSE.txt "$stage/LICENSES/fpconv"
cp deps/xxhash/LICENSE "$stage/LICENSES/xxhash"
cp deps/tre/LICENSE "$stage/LICENSES/tre"
cp deps/croaring/LICENSE "$stage/LICENSES/croaring"
sed -n '/Copyright/,/\*\//p' deps/linenoise/linenoise.h >"$stage/LICENSES/linenoise"
sed -n '/MIT License/,/\*\//p' src/fast_float_strtod.c >"$stage/LICENSES/fast_float"
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "redis", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "modules": "none", "deploymentTarget": "$MACOSX_DEPLOYMENT_TARGET", "sdk": "$(xcrun --show-sdk-version)"}
JSON
gate "$stage"
sign "$stage"
pack redis "$VERSION" "RSALv2 OR SSPL-1.0 OR AGPL-3.0-only"

run="$WORK/test run redis/redis"
rm -rf "$WORK/test run redis"
mkdir -p "$run"
tar -xf "$OUT/redis-$VERSION-arm64.tar.gz" -C "$run"
mv "$WORK/prefix/redis" "$WORK/prefix/redis.moved"
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is in use"
  exit 1
fi
"$run/redis-$VERSION/bin/redis-server" --port $TEST_PORT --bind 127.0.0.1 --dir "$run" --save "" \
  >"$WORK/logs/redis-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
cli="$run/redis-$VERSION/bin/redis-cli"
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
rm -rf "$WORK/test run redis" "$WORK/prefix/redis.moved"
echo "ok   test (PING, SET, GET from a path with a space, build prefix moved away)"
cat "$OUT/redis-$VERSION.json"
