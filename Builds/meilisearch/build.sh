#!/bin/sh
VERSION=1.60.2
URL=https://github.com/meilisearch/meilisearch/releases/download/v$VERSION/meilisearch-macos-apple-silicon
SHA256=c257a00aa20fe22ed13830ba613849e6aa688a8a20fd29bbcb503a11a2c2156d
LICENCES=https://raw.githubusercontent.com/meilisearch/meilisearch/v$VERSION
MIT_SHA256=121168e4b0db909bf16badd9d1c51ad9aa356241487bf02ef69f8d1ef9e4be6f
OPENLDAP_SHA256=310fe25c858a9515fc8c8d7d1f24a67c9496f84a91e0a0e41ea9975b1371e569
TEST_PORT=16701

. "$(dirname "$0")/../common.sh"

case ${URL##*/} in meilisearch-enterprise-*) echo "FAIL ${URL##*/} is the enterprise edition, which is not packed"; exit 1 ;; esac

release=$(fetch "$URL" "meilisearch-$VERSION-macos-apple-silicon" "$SHA256")
mit=$(fetch "$LICENCES/LICENSE-MIT" "meilisearch-$VERSION-LICENSE-MIT" "$MIT_SHA256")
openldap=$(fetch "$LICENCES/LICENSE-OPENLDAP" "meilisearch-$VERSION-LICENSE-OPENLDAP" "$OPENLDAP_SHA256")
stage=$WORK/stage/meilisearch-$VERSION
rm -rf "$stage"
mkdir -p "$stage/bin" "$stage/LICENSES"
cp "$release" "$stage/bin/meilisearch"
chmod 755 "$stage/bin/meilisearch"
cp "$mit" "$stage/LICENSES/meilisearch"
cp "$openldap" "$stage/LICENSES/meilisearch-lmdb"
program=$stage/bin/meilisearch
[ "$(lipo -archs "$program")" = arm64 ] || { echo "FAIL not an arm64 program"; exit 1; }
bad=$(otool -L "$program" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)
[ -z "$bad" ] || { echo "FAIL links $bad"; exit 1; }
codesign --verify --strict "$program" || { echo "FAIL signature"; exit 1; }
signer=$(codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}')
signer=${signer:-not signed}
minos=$(vtool -show-build "$program" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "meilisearch", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked (arm64, system libraries only, signed by: $signer, minos $minos)"
PARTS=$(
  part "$URL" "$release" '"into": "bin", "name": "meilisearch", "executable": true'
  part "$LICENCES/LICENSE-MIT" "$mit" '"into": "LICENSES", "name": "meilisearch"'
  part "$LICENCES/LICENSE-OPENLDAP" "$openldap" '"into": "LICENSES", "name": "meilisearch-lmdb"'
)
pack meilisearch "$VERSION" "MIT, with LMDB under the OpenLDAP licence"

run="$WORK/test run meilisearch"
rm -rf "$run"
mkdir -p "$run"
tar -xf "$OUT/meilisearch-$VERSION-arm64.tar.gz" -C "$run"
if lsof -nP -iTCP:$TEST_PORT -sTCP:LISTEN >/dev/null; then
  echo "FAIL test: port $TEST_PORT is in use"
  exit 1
fi
"$run/meilisearch-$VERSION/bin/meilisearch" --http-addr 127.0.0.1:$TEST_PORT --db-path "$run/data/data.ms" \
  --dump-dir "$run/data/dumps" --snapshot-dir "$run/data/snapshots" --no-analytics \
  >"$WORK/logs/meilisearch-test.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null' EXIT
tries=0
until curl -fs "http://127.0.0.1:$TEST_PORT/health" | grep -q '"status":"available"'; do
  tries=$((tries + 1))
  [ $tries -lt 100 ] || { echo "FAIL test: no answer"; exit 1; }
  sleep 0.1
done
curl -fs "http://127.0.0.1:$TEST_PORT/version" | grep -q "\"pkgVersion\":\"$VERSION\"" ||
  { echo "FAIL test: not version $VERSION"; exit 1; }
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
echo "ok   test (health and version answer on 127.0.0.1 only, from a path with a space; port free after the stop)"
cat "$OUT/meilisearch-$VERSION.json"
