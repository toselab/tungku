#!/bin/sh
VERSION=12.29.0
URL=https://github.com/pnpm/pnpm/releases/download/v$VERSION/pnpm-darwin-arm64.tar.gz
SHA256=4718bb2908ac21ceab16abc4d9d075d9ef4c4998982e95b334846f9386381a52
LICENCE_URL=https://raw.githubusercontent.com/pnpm/pnpm/v$VERSION/LICENSE
LICENCE_SHA256=4b8e2a57502758b2d034ece9cabf19dd098c5609003ed8dbdafd085274f25bd9

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "pnpm-$VERSION-darwin-arm64.tar.gz" "$SHA256")
licence=$(fetch "$LICENCE_URL" "pnpm-$VERSION-LICENSE" "$LICENCE_SHA256")
stage=$WORK/stage/pnpm-$VERSION
rm -rf "$stage"
mkdir -p "$stage/bin" "$stage/LICENSES"
tar -xf "$release" -C "$stage/bin"
cp "$licence" "$stage/LICENSES/pnpm"
program=$stage/bin/pnpm
[ "$(lipo -archs "$program")" = arm64 ] || { echo "FAIL not an arm64 program"; exit 1; }
[ "$(find "$stage" -type f -exec file {} + | grep -c 'Mach-O')" = 1 ] || { echo "FAIL more programs than bin/pnpm"; exit 1; }
bad=$(otool -L "$program" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)
[ -z "$bad" ] || { echo "FAIL links $bad"; exit 1; }
codesign --verify --strict "$program" || { echo "FAIL signature"; exit 1; }
signer=$(codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}')
signer=${signer:-nobody (ad hoc)}
minos=$(vtool -show-build "$program" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "pnpm", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked (arm64, one program, system libraries only, signed by $signer, minos $minos)"
PARTS=$(
  part "$URL" "$release" '"into": "bin"'
  part "$LICENCE_URL" "$licence" '"into": "LICENSES", "name": "pnpm"'
)
pack pnpm "$VERSION" MIT

run="$WORK/test run pnpm"
rm -rf "$run"
mkdir -p "$run/home"
tar -xf "$OUT/pnpm-$VERSION-arm64.tar.gz" -C "$run"
said=$(HOME="$run/home" PNPM_HOME="$run/pnpm" XDG_CACHE_HOME="$run/cache" XDG_DATA_HOME="$run/data" \
  XDG_STATE_HOME="$run/state" XDG_CONFIG_HOME="$run/config" "$run/pnpm-$VERSION/bin/pnpm" --version)
rm -rf "$run"
[ "$said" = "$VERSION" ] || { echo "FAIL test: pnpm says $said"; exit 1; }
echo "ok   test (pnpm $said answers from a path with a space)"
cat "$OUT/pnpm-$VERSION.json"
