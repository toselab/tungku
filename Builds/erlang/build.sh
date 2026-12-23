#!/bin/sh
VERSION=29.2
URL=https://github.com/erlef/otp_builds/releases/download/OTP-$VERSION/otp-aarch64-apple-darwin.tar.gz
SHA256=f9fce77979a54aac1e0a8a7b95c1fa4c2d2e54b4151901dec811b5998384efbb
LICENCE_URL=https://raw.githubusercontent.com/erlang/otp/OTP-$VERSION/LICENSE.txt
LICENCE_SHA256=809fa1ed21450f59827d1e9aec720bbc4b687434fa22283c6cb5dd82a47ab9c0
OTHER_LICENCES_URL=https://raw.githubusercontent.com/erlang/otp/OTP-$VERSION/LICENSES
OTHER_LICENCES="
BSD-2-Clause:06413eaf2855d173db853258579d9f8013d1599c8d7340adc32383ce658352af
BSD-3-Clause:8fff43829a246bf63d422e0bde3ae6300ceed0be445a5d4d0a553f2781002d52
LicenseRef-IETF-MIB:9085f92f25a385ef53dba4ca26c5d770fe3fb18041746574544f619375509e2c
LicenseRef-RSA-PKCS3:7ffa15804690e9fb3538301963adb8a80a420568322d5028dc41ed9a7d5d03a9
LicenseRef-RSA-PKCS5v2-0:d607ae3934f9a407a5ae0f00eda4302e482f7e48d50da5215f3b218bd5a4362c
LicenseRef-scancode-ietf-trust-AND-BSD-2-Clause:6cdeec116a6b825cbdc364eef7ea607b565dd18dfe38e03c25ad41d75208baa8
LicenseRef-scancode-ietf-trust:30a48fff768daa1518c8fed2262315eb61b952951a4470fdac5e212a2f50791d
LicenseRef-scancode-ietf:7ffa15804690e9fb3538301963adb8a80a420568322d5028dc41ed9a7d5d03a9
LicenseRef-scancode-w3c-docs-19990405:f561fd8183fd37f8f38b8f0c1d6d24e3354dc483b4a757033003498c1122105b
LicenseRef-scancode-wxwindows-free-doc-3:2005d5130f8748c4073d33c2699f9e46f3c11846df8cc83849971b53d59277bd
MIT:c181eed254a608399a1059ddf5cb72cb1f1a5841a083aaa30f3e6713853ddf9f
SGI-B-2.0:a846ca68baa78531e85b6622e64ae979a2a9a0d9e69b234c12d44bcb915f2f12
Unicode-3.0:2c7c46406b84c73c756d3024d23b175466c43eafc4354e1e8c485d97c4040ddb
W3C-19980720:3df9c937249ffca4fbce93d3eb6aa8fa3f7b93cf52af8d596792abd9db141bda"
OPENSSL_VERSION=3.5.8
OPENSSL_URL=https://raw.githubusercontent.com/openssl/openssl/openssl-$OPENSSL_VERSION/LICENSE.txt
OPENSSL_SHA256=7d5450cb2d142651b8afa315b5f238efc805dad827d91ba367d8516bc9d49e7a
WXWIDGETS_VERSION=3.2.10
WXWIDGETS_URL=https://github.com/wxWidgets/wxWidgets/releases/download/v$WXWIDGETS_VERSION/wxWidgets-$WXWIDGETS_VERSION.tar.bz2
WXWIDGETS_SHA256=d66e929569947a4a5920699539089a9bda83a93e5f4917fb313a61f0c344b896
WXWIDGETS_TEXTS="docs/licence.txt:wxwidgets docs/lgpl.txt:wxwidgets-lgpl src/zlib/LICENSE:wxwidgets-zlib
src/png/LICENSE:wxwidgets-libpng src/jpeg/README:wxwidgets-jpeg src/tiff/COPYRIGHT:wxwidgets-libtiff
src/expat/expat/COPYING:wxwidgets-expat 3rdparty/nanosvg/LICENSE.txt:wxwidgets-nanosvg
src/stc/scintilla/License.txt:wxwidgets-scintilla"
BUILD=4
MAKER_FOLDER=/tmp/otp-aarch64-apple-darwin

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "otp-$VERSION-aarch64-apple-darwin.tar.gz" "$SHA256")
licence=$(fetch "$LICENCE_URL" "otp-$VERSION-LICENSE.txt" "$LICENCE_SHA256")
openssl_licence=$(fetch "$OPENSSL_URL" "openssl-$OPENSSL_VERSION-LICENSE.txt" "$OPENSSL_SHA256")
wxwidgets=$(fetch "$WXWIDGETS_URL" "wxWidgets-$WXWIDGETS_VERSION.tar.bz2" "$WXWIDGETS_SHA256")
stage=$WORK/stage/erlang-$VERSION
rm -rf "$stage"
mkdir -p "$stage/LICENSES"
tar -xf "$release" -C "$stage"
cp "$licence" "$stage/LICENSES/erlang"
cp "$openssl_licence" "$stage/LICENSES/openssl"
for pair in $WXWIDGETS_TEXTS; do
  tar -xOf "$wxwidgets" "wxWidgets-$WXWIDGETS_VERSION/${pair%:*}" >"$stage/LICENSES/${pair#*:}"
done
grep -q "^Notices inside wxWidgets $WXWIDGETS_VERSION " "$ROOT/Builds/erlang/wxwidgets-notices" ||
  { echo "FAIL wxwidgets-notices is of another wxWidgets than $WXWIDGETS_VERSION"; exit 1; }
cp "$ROOT/Builds/erlang/wxwidgets-notices" "$stage/LICENSES/wxwidgets-notices"
for pin in $OTHER_LICENCES; do
  text=$(fetch "$OTHER_LICENCES_URL/${pin%:*}.txt" "otp-$VERSION-LICENSES-${pin%:*}.txt" "${pin#*:}")
  cp "$text" "$stage/LICENSES/erlang-${pin%:*}"
done
packed=$(cat "$stage/releases/${VERSION%%.*}/OTP_VERSION")
[ "$packed" = "$VERSION" ] || { echo "FAIL the archive holds Erlang $packed"; exit 1; }
sed -i '' -e "s|find_rootdir \"\$0\" \"$MAKER_FOLDER\"|find_rootdir \"\$(realpath \"\$0\")\" \"\"|" -e '1a\
# Changed from the file in the release of erlef/otp_builds: the folder is found through a symlink, and the build folder of that release is not looked in.
' "$stage/bin/erl" "$stage/bin/start" "$stage"/erts-*/bin/erl "$stage"/erts-*/bin/start
bad=$(grep -r -l -F "$MAKER_FOLDER" "$stage/bin" "$stage"/erts-*/bin "$stage/releases" || true)
[ -z "$bad" ] || { echo "FAIL the maker's folder is looked in by $bad"; exit 1; }
bad=$(for command in "$stage"/bin/*; do sed -n '1{/^#!/p;q;}' "$command"; done | grep -v -x '#!/bin/sh' || true)
[ -z "$bad" ] || { echo "FAIL a command in bin starts with $bad"; exit 1; }
if grep -r -q -F "$WORK" "$stage"; then echo "FAIL the build folder's path is in the archive"; exit 1; fi
programs=$(find "$stage" -type f -exec file {} + |
  awk -F': +' '/: +Mach-O .*(executable|shared library|bundle)/ {print $1}')
emulator=$(echo "$programs" | grep -x "$stage/erts-[0-9.]*/bin/beam.smp") || { echo "FAIL no beam.smp"; exit 1; }
echo "$programs" | while read -r program; do
  lipo -archs "$program" | grep -q -w arm64 || { echo "FAIL not an arm64 program: $program"; exit 1; }
  bad=$(otool -L "$program" | awk '/^\t/ {print $1}' | grep -v -E '^(/usr/lib/|/System/Library/)' || true)
  [ -z "$bad" ] || { echo "FAIL $program links $bad"; exit 1; }
  codesign --verify --strict "$program" || { echo "FAIL signature: $program"; exit 1; }
done
signer=$(echo "$programs" | while read -r program; do
  codesign -dvv "$program" 2>&1 | awk -F= '$1 == "Authority" {print $2; exit}'
done | sort -u)
signer=${signer:-nobody (ad hoc)}
minos=$(vtool -show-build "$emulator" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "erlang", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by the Erlang Ecosystem Foundation (erlef/otp_builds)", "libraries": {"openssl": "$OPENSSL_VERSION", "wxwidgets": "$WXWIDGETS_VERSION"}, "changed": "erl and start find their folder through a symlink and never look in the maker's folder", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked ($(echo "$programs" | wc -l | tr -d ' ') programs, arm64, system libraries only, signed by $signer, minos $minos)"
pack erlang "$VERSION" Apache-2.0

run="$WORK/test run erlang"
rm -rf "$run"
mkdir -p "$run/home" "$run/links"
tar -xf "$OUT/erlang-$VERSION-arm64.tar.gz" -C "$run"
home="$run/erlang-$VERSION"
bin="$home/bin"
export HOME="$run/home"
said=$("$bin/erl" -noshell -eval 'io:format("~s ~s~n", [erlang:system_info(otp_release), code:root_dir()]), halt().')
[ "$said" = "${VERSION%%.*} $home" ] || { echo "FAIL test: erl says $said"; exit 1; }
ln -s "$bin/erl" "$run/links/erl"
linked=$("$run/links/erl" -noshell -eval 'io:format("~s~n", [code:root_dir()]), halt().')
[ "$linked" = "$home" ] || { echo "FAIL test: erl through a link says $linked"; exit 1; }
crypto=$("$bin/erl" -noshell -eval '{ok, _} = application:ensure_all_started(ssl), [{_, _, Library}] = crypto:info_lib(), io:format("~s~n", [Library]), halt().')
printf -- '-module(hello).\n-export([say/0]).\nsay() -> io:format("hello from erlc~n").\n' >"$run/hello.erl"
printf '#!/usr/bin/env escript\nmain(_) -> io:format("hello from escript~n").\n' >"$run/hello.escript"
"$bin/erlc" -o "$run" "$run/hello.erl"
compiled=$("$bin/erl" -noshell -pa "$run" -eval 'hello:say(), halt().')
script=$("$bin/escript" "$run/hello.escript")
rm -rf "$run"
[ "$compiled|$script" = "hello from erlc|hello from escript" ] || { echo "FAIL test: the programs say $compiled and $script"; exit 1; }
case $crypto in
"OpenSSL $OPENSSL_VERSION "*) echo "ok   test (erl starts crypto and ssl ($crypto), runs a module erlc compiled and escript runs a script, from a path with a space and through a link)" ;;
*) echo "FAIL test: crypto says $crypto"; exit 1 ;;
esac
cat "$OUT/erlang-$VERSION.json"
