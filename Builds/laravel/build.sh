#!/bin/sh
VERSION=0.5.5
URL=https://github.com/laravel/cli-releases/releases/download/v$VERSION/laravel-cli-aarch64-apple-darwin.tar.xz
SHA256=684a6b83950a8806856b842f44c868ce6c011918049f7c037e2a87289659488a

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "laravel-cli-$VERSION-aarch64-apple-darwin.tar.xz" "$SHA256")
stage=$WORK/stage/laravel-$VERSION
rm -rf "$stage"
mkdir -p "$stage/bin" "$stage/LICENSES"
folder=laravel-cli-aarch64-apple-darwin
tar -xf "$release" -C "$stage/bin" --strip-components 1 "$folder/laravel"
tar -xf "$release" -C "$stage/LICENSES" --strip-components 1 "$folder/LICENSE.md"
[ "$(ls "$stage/bin") $(ls "$stage/LICENSES")" = "laravel LICENSE.md" ] ||
  { echo "FAIL more files than bin/laravel and LICENSES/LICENSE.md"; exit 1; }
program=$stage/bin/laravel
[ "$(lipo -archs "$program")" = arm64 ] || { echo "FAIL not an arm64 program"; exit 1; }
bad=$(otool -L "$program" | tail -n +2 | awk '{print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)
[ -z "$bad" ] || { echo "FAIL links $bad"; exit 1; }
codesign --verify --strict "$program" || { echo "FAIL signature"; exit 1; }
signer=$(codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}')
minos=$(vtool -show-build "$program" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "laravel", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "signedBy": "${signer:-ad hoc}", "minos": "$minos"}
JSON
echo "ok   checked (arm64, one program, system libraries only, signed by ${signer:-ad hoc}, minos $minos)"
PARTS=$(
  part "$URL" "$release" '"strip": 1, "into": "bin", "only": ["'$folder'/laravel"]'
  part "$URL" "$release" '"strip": 1, "into": "LICENSES", "only": ["'$folder'/LICENSE.md"]'
)
pack laravel "$VERSION" "MIT, see LICENSES"

run="$WORK/test run laravel"
rm -rf "$run"
mkdir -p "$run/home"
tar -xf "$OUT/laravel-$VERSION-arm64.tar.gz" -C "$run"
said=$(HOME="$run/home" "$run/laravel-$VERSION/bin/laravel" --version </dev/null)
rm -rf "$run"
[ "$said" = "Laravel CLI $VERSION" ] || { echo "FAIL test: it says $said"; exit 1; }
echo "ok   test ($said, from a path with a space)"
cat "$OUT/laravel-$VERSION.json"
