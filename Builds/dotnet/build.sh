#!/bin/sh
VERSION=10.0.405
URL=https://builds.dotnet.microsoft.com/dotnet/Sdk/$VERSION/dotnet-sdk-$VERSION-osx-arm64.tar.gz
SHA256=e9a9245d260d7d1b988906d5758749454d2b1448fd3cabee219cf753eedcec32
SHA512=4930fde3d05c805ea811953d18fdad639dc5b06d865a24a5cbfa19552ec136b5cd30795d73c9cac5df4ec7e3f8c9236df154d2edb3ee3adbee0156f674cf4543

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "dotnet-sdk-$VERSION-osx-arm64.tar.gz" "$SHA256")
[ "$(shasum -a 512 "$release" | cut -d' ' -f1)" = "$SHA512" ] || { echo "FAIL not the SHA-512 its maker publishes"; exit 1; }
stage=$WORK/stage/dotnet-$VERSION
rm -rf "$stage"
mkdir -p "$stage/LICENSES"
tar -xf "$release" -C "$stage"
cp "$stage/LICENSE.txt" "$stage/LICENSES/dotnet"
programs=$(find "$stage" -type f -exec file {} + |
  awk -F': +' '/: +Mach-O .*(executable|shared library|bundle)/ {print $1}')
echo "$programs" | grep -q -x "$stage/dotnet" || { echo "FAIL no dotnet"; exit 1; }
echo "$programs" | while read -r program; do
  lipo -archs "$program" | grep -q -w arm64 || { echo "FAIL not an arm64 program: $program"; exit 1; }
  for library in $(otool -L "$program" | awk '/^\t/ {print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)'); do
    case $library in
    @rpath/*) echo "$programs" | grep -q -F "/${library#@rpath/}" || { echo "FAIL $program links $library, not in the archive"; exit 1; } ;;
    *) echo "FAIL $program links $library"; exit 1 ;;
    esac
  done
  bad=$(otool -l "$program" | awk '$1 == "cmd" {rpath = $2 == "LC_RPATH"} rpath && $1 == "path" {print $2}' |
    grep -v '^@loader_path' || true)
  [ -z "$bad" ] || { echo "FAIL $program looks for libraries in $bad"; exit 1; }
  codesign --verify --strict "$program" || { echo "FAIL signature: $program"; exit 1; }
done
signer=$(echo "$programs" | while read -r program; do
  codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}'
done | sort -u)
minos=$(vtool -show-build "$stage/dotnet" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "dotnet", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked ($(echo "$programs" | wc -l | tr -d ' ') programs, arm64, system and own libraries only, signed by $signer, minos $minos)"
PARTS=$(
  part "$URL" "$release"
  part "$URL" "$release" '"into": "LICENSES", "only": ["./LICENSE.txt"]'
)
MOVES='"LICENSES/LICENSE.txt": "LICENSES/dotnet"'
pack dotnet "$VERSION" "MIT and others, see ThirdPartyNotices.txt"

run="$WORK/test run dotnet"
rm -rf "$run"
mkdir -p "$run/home" "$run/tmp"
tar -xf "$OUT/dotnet-$VERSION-arm64.tar.gz" -C "$run"
dotnet="$run/dotnet-$VERSION/dotnet"
export HOME="$run/home" DOTNET_CLI_HOME="$run/home" NUGET_PACKAGES="$run/nuget" TMPDIR="$run/tmp" \
  DOTNET_CLI_TELEMETRY_OPTOUT=1 DOTNET_NOLOGO=1 DOTNET_GENERATE_ASPNET_CERTIFICATE=false \
  DOTNET_ADD_GLOBAL_TOOLS_TO_PATH=false
version=$("$dotnet" --version)
"$dotnet" new console --no-restore -o "$run/hello" >"$WORK/logs/dotnet-test.log" 2>&1
printf '<configuration><packageSources><clear /></packageSources></configuration>\n' >"$run/hello/nuget.config"
said=$("$dotnet" run --disable-build-servers --project "$run/hello" 2>>"$WORK/logs/dotnet-test.log")
left=$(pgrep -f "$run/" || true)
rm -rf "$run"
[ "$version" = "$VERSION" ] || { echo "FAIL test: dotnet says $version"; exit 1; }
[ "$said" = "Hello, World!" ] || { echo "FAIL test: the program says $said (see $WORK/logs/dotnet-test.log)"; exit 1; }
[ -z "$left" ] || { echo "FAIL test: still running: $left"; exit 1; }
echo "ok   test (dotnet makes, builds and runs a console program offline, from a path with a space)"
cat "$OUT/dotnet-$VERSION.json"
