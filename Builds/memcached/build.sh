#!/bin/sh
VERSION=1.6.47
URL=https://www.memcached.org/files/memcached-$VERSION.tar.gz
SHA1=e1984c72dc641ababf811534919964beae55e56e
SHA256=1a8ecf423b528147f8fb7a1ef36228e09e705ca58f8f8aa2efc09e7d43b5b13e
ITOA_URL=https://raw.githubusercontent.com/memcached/memcached/$VERSION/LICENSE.itoa_ljust
ITOA_SHA256=f518ff367a96c5e435e1335b5be6586f25e149ee98cfb86378c660654309afa5
TEST_PORT=16401
BUILD=2

. "$(dirname "$0")/../common.sh"

dep libevent
tools pkg-config
libevent_recipe=$ROOT/Builds/deps/libevent/build.sh
libevent_version=$(sed -n 's/^VERSION=//p' "$libevent_recipe")
libevent_sha256=$(sed -n 's/^SHA256=//p' "$libevent_recipe")
source_archive=$(fetch "$URL" "memcached-$VERSION.tar.gz" "$SHA256")
[ "$(shasum -a 1 "$source_archive" | cut -d' ' -f1)" = "$SHA1" ] || { echo "SHA-1 mismatch"; exit 1; }
itoa_licence=$(fetch "$ITOA_URL" "memcached-$VERSION-LICENSE.itoa_ljust" "$ITOA_SHA256")
src=$WORK/src/memcached
stage=$WORK/stage/memcached-$VERSION
rm -rf "$src" "$stage" "$WORK/prefix/memcached"
mkdir -p "$src" "$stage/bin" "$stage/LICENSES"
tar -xf "$source_archive" -C "$src"
cd "$src/memcached-$VERSION"
step memcached-configure ./configure --prefix="$WORK/prefix/memcached" \
  --with-libevent="$DEPS/libevent" --disable-sasl --disable-tls --disable-docs --disable-coverage
step memcached-make make -j"$JOBS"
step memcached-install make install
cp "$WORK/prefix/memcached/bin/memcached" "$stage/bin/"
cp COPYING "$stage/LICENSES/memcached"
cp LICENSE.bipbuffer "$stage/LICENSES/bipbuffer"
cp "$itoa_licence" "$stage/LICENSES/itoa_ljust"
sed -n '1,/\*\//p' xxhash.h >"$stage/LICENSES/xxhash"
cp vendor/mcmc/LICENSE "$stage/LICENSES/mcmc"
cp "$DEPS/libevent/LICENSES/libevent" "$stage/LICENSES/libevent"
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "memcached", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "libraries": [{"name": "libevent", "version": "$libevent_version", "sourceSha256": "$libevent_sha256", "linked": "static"}], "deploymentTarget": "$MACOSX_DEPLOYMENT_TARGET", "sdk": "$(xcrun --show-sdk-version)"}
JSON
gate "$stage"
sign "$stage"
pack memcached "$VERSION" BSD-3-Clause

run="$WORK/test run memcached/memcached"
rm -rf "$WORK/test run memcached"
mkdir -p "$run"
tar -xf "$OUT/memcached-$VERSION-arm64.tar.gz" -C "$run"
mv "$WORK/prefix/memcached" "$WORK/prefix/memcached.moved"
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is in use"
  exit 1
fi
"$run/memcached-$VERSION/bin/memcached" -l 127.0.0.1 -p $TEST_PORT -U 0 \
  >"$WORK/logs/memcached-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
tries=0
until /usr/bin/nc -z 127.0.0.1 $TEST_PORT 2>/dev/null; do
  tries=$((tries + 1))
  [ $tries -lt 50 ] || { echo "FAIL test: no listener"; exit 1; }
  sleep 0.1
done
answer=$(printf 'set build:key 0 0 5\r\nhello\r\nget build:key\r\nstats\r\nquit\r\n' |
  /usr/bin/nc -w 5 127.0.0.1 $TEST_PORT | tr -d '\r')
echo "$answer" >>"$WORK/logs/memcached-test.log"
echo "$answer" | grep -q -x STORED || { echo "FAIL test: set"; exit 1; }
echo "$answer" | grep -x -A1 'VALUE build:key 0 5' | grep -q -x hello || { echo "FAIL test: get"; exit 1; }
echo "$answer" | grep -q -x "STAT version $VERSION" || { echo "FAIL test: stats"; exit 1; }
kill $pid
wait $pid 2>/dev/null || true
trap - EXIT
rm -rf "$WORK/test run memcached" "$WORK/prefix/memcached.moved"
echo "ok   test (set, get, stats from a path with a space, build prefix moved away)"
cat "$OUT/memcached-$VERSION.json"
