#!/bin/sh
VERSION=1.35.1
URL=https://github.com/axllent/mailpit/releases/download/v$VERSION/mailpit-darwin-arm64.tar.gz
SHA256=b4a10f859ceaef30f19aa320571a4ea0c885d127e67dcede2bb4da66dd15443a
TEST_PORT=16405
TEST_PAGE_PORT=16406

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "mailpit-$VERSION-darwin-arm64.tar.gz" "$SHA256")
src=$WORK/src/mailpit
stage=$WORK/stage/mailpit-$VERSION
rm -rf "$src" "$stage"
mkdir -p "$src" "$stage/bin" "$stage/LICENSES"
tar -xf "$release" -C "$src"
cp "$src/mailpit" "$stage/bin/mailpit"
cp "$src/LICENSE" "$stage/LICENSES/mailpit"
program=$stage/bin/mailpit
[ "$(lipo -archs "$program")" = arm64 ] || { echo "FAIL not an arm64 program"; exit 1; }
bad=$(otool -L "$program" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)
[ -z "$bad" ] || { echo "FAIL links $bad"; exit 1; }
codesign --verify --strict "$program" || { echo "FAIL signature"; exit 1; }
minos=$(vtool -show-build "$program" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "mailpit", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "minos": "$minos"}
JSON
echo "ok   checked (arm64, system libraries only, signature valid, minos $minos)"
PARTS=$(
  part "$URL" "$release" '"into": "bin", "only": ["mailpit"]'
  part "$URL" "$release" '"into": "LICENSES", "only": ["LICENSE"]'
)
MOVES='"LICENSES/LICENSE": "LICENSES/mailpit"'
pack mailpit "$VERSION" MIT

run="$WORK/test run mailpit"
rm -rf "$run"
mkdir -p "$run"
tar -xf "$OUT/mailpit-$VERSION-arm64.tar.gz" -C "$run"
for port in $TEST_PORT $TEST_PAGE_PORT; do
  if lsof -nP -iTCP:$port -sTCP:LISTEN >/dev/null; then
    echo "FAIL test: port $port is in use"
    exit 1
  fi
done
"$run/mailpit-$VERSION/bin/mailpit" --smtp 127.0.0.1:$TEST_PORT --listen 127.0.0.1:$TEST_PAGE_PORT \
  --database "$run/mail.db" --disable-version-check >"$WORK/logs/mailpit-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
tries=0
until /usr/bin/nc -z 127.0.0.1 $TEST_PORT 2>/dev/null && /usr/bin/nc -z 127.0.0.1 $TEST_PAGE_PORT 2>/dev/null; do
  tries=$((tries + 1))
  [ $tries -lt 50 ] || { echo "FAIL test: no listener"; exit 1; }
  sleep 0.1
done
printf 'From: a@example.test\r\nTo: b@example.test\r\nSubject: build check\r\n\r\nhello\r\n' >"$run/mail.txt"
curl -sS --url "smtp://127.0.0.1:$TEST_PORT" --mail-from a@example.test --mail-rcpt b@example.test \
  -T "$run/mail.txt" || { echo "FAIL test: mail not accepted"; exit 1; }
curl -sS "http://127.0.0.1:$TEST_PAGE_PORT/api/v1/messages" | grep -q '"Subject":"build check"' ||
  { echo "FAIL test: mail not listed"; exit 1; }
kill $pid
wait $pid 2>/dev/null || true
trap - EXIT
rm -rf "$run"
echo "ok   test (a mail sent over SMTP is listed by the web page's API, from a path with a space)"
cat "$OUT/mailpit-$VERSION.json"
