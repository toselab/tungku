#!/bin/sh
VERSION=1.20.5
OTP=29
URL=https://github.com/elixir-lang/elixir/releases/download/v$VERSION/elixir-otp-$OTP.zip
SHA256=f424d6f0bb710a1d4898f2645d8ad6cab3f5eab8d71848c0dda2579d3a8e8a06

. "$(dirname "$0")/../common.sh"

erlang=$(ls "$OUT"/erlang-"$OTP".*-arm64.tar.gz 2>/dev/null | sort -V | tail -1)
[ -f "$erlang" ] || { echo "FAIL elixir needs a packed Erlang $OTP: run Builds/erlang/build.sh first"; exit 1; }
release=$(fetch "$URL" "elixir-$VERSION-otp-$OTP.zip" "$SHA256")
stage=$WORK/stage/elixir-$VERSION
rm -rf "$stage"
mkdir -p "$stage/LICENSES"
unzip -q "$release" -d "$stage"
cp "$stage/LICENSE" "$stage/LICENSES/elixir"
packed=$(cat "$stage/VERSION")
[ "$packed" = "$VERSION" ] || { echo "FAIL the archive holds Elixir $packed"; exit 1; }
programs=$(find "$stage" -type f -exec file {} + | awk -F': +' '/: +Mach-O/ {print $1}')
[ -z "$programs" ] || { echo "FAIL programs in an archive of scripts: $programs"; exit 1; }
bad=$(for command in "$stage"/bin/*; do sed -n '1{/^#!/p;q;}' "$command"; done |
  grep -v -x -e '#!/bin/sh' -e '#!/usr/bin/env elixir' || true)
[ -z "$bad" ] || { echo "FAIL a command in bin starts with $bad"; exit 1; }
if grep -r -q -F "$WORK" "$stage"; then echo "FAIL the build folder's path is in the archive"; exit 1; fi
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "elixir", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by its maker", "testedWith": "$(basename "$erlang" -arm64.tar.gz | sed 's/-b[0-9]*$//')"}
JSON
echo "ok   checked (scripts and compiled modules only, no program to sign, for Erlang $OTP)"
PARTS=$(
  part "$URL" "$release"
  part "$URL" "$release" '"into": "LICENSES", "only": ["LICENSE"]'
)
MOVES='"LICENSES/LICENSE": "LICENSES/elixir"'
pack elixir "$VERSION" Apache-2.0

run="$WORK/test run elixir"
rm -rf "$run"
mkdir -p "$run/home"
tar -xf "$OUT/elixir-$VERSION-arm64.tar.gz" -C "$run"
tar -xf "$erlang" -C "$run"
export HOME="$run/home" MIX_HOME="$run/mix" HEX_HOME="$run/hex" LC_ALL=en_US.UTF-8
PATH="$(echo "$run"/erlang-*/bin):$run/elixir-$VERSION/bin:$PATH"
said=$(elixir -e 'IO.puts("#{System.version()} #{System.otp_release()}")')
[ "$said" = "$VERSION $OTP" ] || { echo "FAIL test: elixir says $said"; exit 1; }
step elixir-new /bin/sh -c 'cd "$1" && mix new hello' _ "$run"
step elixir-test /bin/sh -c 'cd "$1" && mix test' _ "$run/hello"
rm -rf "$run"
echo "ok   test (elixir answers on Erlang $OTP, mix makes a project and its tests pass offline, from a path with a space)"
cat "$OUT/elixir-$VERSION.json"
