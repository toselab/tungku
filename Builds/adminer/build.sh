#!/bin/sh
VERSION=6.3.2
URL=https://github.com/vrana/adminer/releases/download/v$VERSION/adminer-$VERSION.zip
SHA256=39c09793e915ced1ce296e8640689872f45c4fa3d88b34faf351ae4837663592
APACHE_URL=https://www.apache.org/licenses/LICENSE-2.0.txt
APACHE_SHA256=cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30
BUILD=2
TEST_PORT=16402

. "$(dirname "$0")/../common.sh"

packed=$(ls "$OUT"/php-*-arm64.tar.gz 2>/dev/null | sort -V | tail -1)
if ! ls -d "$WORK"/stage/php-*/bin/php >/dev/null 2>&1 && [ -f "$packed" ]; then
  mkdir -p "$WORK/stage"
  tar -xf "$packed" -C "$WORK/stage"
fi
php=$(ls -d "$WORK"/stage/php-*/bin/php 2>/dev/null | sort -V | tail -1)
[ -x "$php" ] || { echo "FAIL adminer needs a built PHP: run Builds/php/build.sh first"; exit 1; }
source_archive=$(fetch "$URL" "adminer-$VERSION.zip" "$SHA256")
apache=$(fetch "$APACHE_URL" "apache-LICENSE-2.0.txt" "$APACHE_SHA256")
src=$WORK/src/adminer
stage=$WORK/stage/adminer-$VERSION
rm -rf "$src" "$stage"
mkdir -p "$src" "$stage/LICENSES"
unzip -q "$source_archive" -d "$src"
cd "$src/adminer-$VERSION"
step adminer-compile "$php" -n compile.php
cp "adminer-$VERSION.php" "$stage/adminer.php"
cp LICENSE "$stage/LICENSES/adminer"
cp "$apache" "$stage/LICENSES/apache-2.0"
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "adminer", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "licence": "Apache-2.0, taken from the maker's offer of $(cat LICENSE)", "builtWith": "$(basename "$(dirname "$(dirname "$php")")")"}
JSON
pack adminer "$VERSION" Apache-2.0

run="$WORK/test run adminer"
rm -rf "$run"
mkdir -p "$run/served/pages"
tar -xf "$OUT/adminer-$VERSION-arm64.tar.gz" -C "$run"
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is in use"
  exit 1
fi
"$php" -n -d "session.save_path=$run" -t "$run/served/pages" \
  -S 127.0.0.1:$TEST_PORT "$run/adminer-$VERSION/adminer.php" \
  >"$WORK/logs/adminer-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
tries=0
until /usr/bin/nc -z 127.0.0.1 $TEST_PORT 2>/dev/null; do
  tries=$((tries + 1))
  [ $tries -lt 50 ] || { echo "FAIL test: no listener"; exit 1; }
  sleep 0.1
done
page=$(curl -s -w '%{http_code}' "http://127.0.0.1:$TEST_PORT/")
case "$page" in *Adminer*200) ;; *) echo "FAIL test: no login page"; exit 1 ;; esac
kill $pid
wait $pid 2>/dev/null || true
trap - EXIT
rm -rf "$run"
echo "ok   test (login page from a path with a space)"
cat "$OUT/adminer-$VERSION.json"
