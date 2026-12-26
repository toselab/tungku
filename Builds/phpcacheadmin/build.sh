#!/bin/sh
VERSION=2.8.0
URL=https://github.com/RobiNN1/phpCacheAdmin/archive/refs/tags/$VERSION.tar.gz
SHA256=e541c001dc70b89a9ad839f158e4e4eee4ff038a3c21f418dbba45c6f2d974f4
TEST_PORT=16706
CLOSED_PORTS="16758 16759"

. "$(dirname "$0")/../common.sh"

source_archive=$(fetch "$URL" "phpCacheAdmin-$VERSION.tar.gz" "$SHA256")
stage=$WORK/stage/phpcacheadmin-$VERSION
rm -rf "$stage"
mkdir -p "$stage"
tar -xf "$source_archive" -C "$stage" --strip-components 1
[ -f "$stage/twig.phar" ] && [ -f "$stage/predis.phar" ] ||
  { echo "FAIL the release no longer carries Twig and Predis: it would need Composer"; exit 1; }
mkdir -p "$stage/LICENSES"
cp "$stage/LICENSE" "$stage/LICENSES/phpcacheadmin"
php=$(ls -d "$ROOT"/.work/run/programs/php-8.5.*/bin/php 2>/dev/null | sort -V | tail -1)
tested=none
[ ! -x "$php" ] || tested=$(basename "$(dirname "$(dirname "$php")")")
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "phpcacheadmin", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "testedWith": "$tested"}
JSON
PARTS=$(
  part "$URL" "$source_archive" '"strip": 1'
  part "$URL" "$source_archive" "\"strip\": 1, \"into\": \"LICENSES\", \"only\": [\"phpCacheAdmin-$VERSION/LICENSE\"]"
)
MOVES='"LICENSES/LICENSE": "LICENSES/phpcacheadmin"'
pack phpcacheadmin "$VERSION" MIT

if [ ! -x "$php" ]; then
  echo "skip test (no PHP 8.5 in .work/run/programs: run scripts/install-programs)"
  cat "$OUT/phpcacheadmin-$VERSION.json"
  exit 0
fi
run="$WORK/test run phpcacheadmin"
rm -rf "$run"
mkdir -p "$run"
tar -xf "$OUT/phpcacheadmin-$VERSION-arm64.tar.gz" -C "$run"
"$php" -n -l "$run/phpcacheadmin-$VERSION/index.php" >/dev/null || { echo "FAIL test: index.php does not lint"; exit 1; }
for port in $TEST_PORT $CLOSED_PORTS; do
  if lsof -nP -iTCP:$port -sTCP:LISTEN >/dev/null; then
    echo "FAIL test: port $port is in use"
    exit 1
  fi
done
PCA_REDIS_0_PORT=${CLOSED_PORTS% *} PCA_MEMCACHED_0_PORT=${CLOSED_PORTS#* } PCA_TMPDIR="$run/tmp" \
  PCA_METRICSDIR="$run/tmp/metrics" PCA_TWIGCACHE="$run/tmp/twig" \
  "$php" -n -S 127.0.0.1:$TEST_PORT -t "$run/phpcacheadmin-$VERSION" >"$WORK/logs/phpcacheadmin-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
tries=0
until /usr/bin/nc -z 127.0.0.1 $TEST_PORT 2>/dev/null; do
  tries=$((tries + 1))
  [ $tries -lt 50 ] || { echo "FAIL test: no listener"; exit 1; }
  sleep 0.1
done
page=$(curl -s -w '%{http_code}' "http://127.0.0.1:$TEST_PORT/?dashboard=redis")
case "$page" in *"<title>Redis (Localhost) - phpCacheAdmin"*200) ;; *) echo "FAIL test: no Redis page"; exit 1 ;; esac
! grep -q -E 'PHP (Fatal|Warning|Deprecated|Parse)' "$WORK/logs/phpcacheadmin-test.log" || { echo "FAIL test: PHP complains"; exit 1; }
ls "$run/tmp/twig" >/dev/null || { echo "FAIL test: no cache in the data folder"; exit 1; }
[ ! -e "$run/phpcacheadmin-$VERSION/tmp" ] || { echo "FAIL test: it wrote into its own folder"; exit 1; }
kill $pid
wait $pid 2>/dev/null || true
trap - EXIT
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is still in use"
  exit 1
fi
rm -rf "$run"
echo "ok   test (index.php lints and the Redis page renders on $tested with no Composer, cache outside the program, from a path with a space)"
cat "$OUT/phpcacheadmin-$VERSION.json"
