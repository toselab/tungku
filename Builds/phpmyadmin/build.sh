#!/bin/sh
VERSION=5.2.3
URL=https://files.phpmyadmin.net/phpMyAdmin/$VERSION/phpMyAdmin-$VERSION-all-languages.tar.xz
SHA256=57881348297c4412f86c410547cf76b4d8a236574dd2c6b7d6a2beebe7fc44e3
TEST_PORT=16408
BUILD=3

. "$(dirname "$0")/../common.sh"

php=$(ls -d "$WORK"/stage/php-*/bin/php 2>/dev/null | sort -V | tail -1)
[ -x "$php" ] || { echo "FAIL phpmyadmin needs a built PHP: run Builds/php/build.sh first"; exit 1; }
source_archive=$(fetch "$URL" "phpMyAdmin-$VERSION-all-languages.tar.xz" "$SHA256")
stage=$WORK/stage/phpmyadmin-$VERSION
rm -rf "$stage"
mkdir -p "$stage"
tar -xf "$source_archive" -C "$stage" --strip-components 1
rm -rf "$stage/setup" "$stage/examples" "$stage/config.sample.inc.php"
cp "$ROOT/Builds/phpmyadmin/vendor_config.php" "$stage/libraries/vendor_config.php"
mkdir -p "$stage/LICENSES"
cp "$stage/LICENSE" "$stage/LICENSES/phpmyadmin"
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "phpmyadmin", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "testedWith": "$(basename "$(dirname "$(dirname "$php")")")"}
JSON
top=phpMyAdmin-$VERSION-all-languages
PARTS=$(
  part "$URL" "$source_archive" "\"strip\": 1, \"without\": [\"$top/setup\", \"$top/examples\", \"$top/config.sample.inc.php\", \"$top/libraries/vendor_config.php\"]"
  part "$URL" "$source_archive" "\"strip\": 1, \"into\": \"LICENSES\", \"only\": [\"$top/LICENSE\"]"
  printf '{"text": %s, "into": "libraries", "name": "vendor_config.php"}\n' "$(python3 -I -c 'import json, sys; print(json.dumps(open(sys.argv[1]).read()))' "$ROOT/Builds/phpmyadmin/vendor_config.php")"
)
MOVES='"LICENSES/LICENSE": "LICENSES/phpmyadmin"'
pack phpmyadmin "$VERSION" GPL-2.0-only

run="$WORK/test run phpmyadmin"
rm -rf "$run"
mkdir -p "$run/programs" "$run/services/phpmyadmin/tmp" "$run/sessions"
tar -xf "$OUT/phpmyadmin-$VERSION-arm64.tar.gz" -C "$run/programs"
cat >"$run/services/phpmyadmin/config.inc.php" <<'PHP'
<?php
$cfg['blowfish_secret'] = 'only for the test of this recipe';
$cfg['Servers'][1] = ['host' => '127.0.0.1', 'auth_type' => 'cookie'];
PHP
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is in use"
  exit 1
fi
"$php" -n -d display_errors=On -d error_reporting=E_ALL -d "session.save_path=$run/sessions" -S 127.0.0.1:$TEST_PORT \
  -t "$run/programs/phpmyadmin-$VERSION" >"$WORK/logs/phpmyadmin-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
tries=0
until /usr/bin/nc -z 127.0.0.1 $TEST_PORT 2>/dev/null; do
  tries=$((tries + 1))
  [ $tries -lt 50 ] || { echo "FAIL test: no listener"; exit 1; }
  sleep 0.1
done
page=$(curl -s -w '%{http_code}' "http://127.0.0.1:$TEST_PORT/")
case "$page" in *pma_username*200) ;; *) echo "FAIL test: no sign-in page"; exit 1 ;; esac
case "$page" in *Deprecated*|*Warning*|*"Fatal error"*) echo "FAIL test: PHP complains"; exit 1 ;; esac
[ ! -e "$run/programs/phpmyadmin-$VERSION/setup" ] || { echo "FAIL test: the setup pages are packed"; exit 1; }
ls "$run/services/phpmyadmin/tmp/twig" >/dev/null || { echo "FAIL test: no cache in the data folder"; exit 1; }
kill $pid
wait $pid 2>/dev/null || true
trap - EXIT
rm -rf "$run"
echo "ok   test (sign-in page on $(basename "$(dirname "$(dirname "$php")")"), settings and cache outside the program)"
cat "$OUT/phpmyadmin-$VERSION.json"
