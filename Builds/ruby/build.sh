#!/bin/sh
case ${1:-4.0} in
4.0)
  VERSION=4.0.10 RELEASE=4.0.10 TAG=v4.0.10
  SHA256=e25646145e6502c64a6c95531e2e04ad0e75b0a1aa0efa444ba741a7601b0dab
  COPYING_SHA256=4ebe48076b3ee165fbb9350aa8a9552f8043c8ed8a7edca2089133d33c1ea45f
  LEGAL_SHA256=a74812486cffbdc55141a5d9f165d782cbb202660d827622ec966237d4717b99
  ;;
3.4)
  VERSION=3.4.13 RELEASE=3.4.13-1 TAG=v3_4_13
  SHA256=ad38145d8e2f5e45405adbcfe1fb1b20ce17619ab4ffb0b117df04d974c7dbb2
  COPYING_SHA256=967586d538a28955ec2541910cf63c5ac345fcdea94bfb1f1705a1f6eb36bcbb
  LEGAL_SHA256=a2021e52d5d6adf7e3f45aab9d2b860ce03cdf6153776853e11d5668193eecfd
  ;;
*) echo "usage: build.sh [4.0|3.4]"; exit 2 ;;
esac
BSDL_SHA256=36a9a6e7347214bbba599a412617204e65bff065dcbe5c46f5cb454c80de9eb0
LINE=${VERSION%.*}
URL=https://github.com/jdx/ruby/releases/download/$RELEASE/ruby-$VERSION.macos.tar.gz
LICENCE_URL=https://raw.githubusercontent.com/ruby/ruby/$TAG
RAW=https://raw.githubusercontent.com
OPENSSL_VERSION=3.5.5
OPENSSL_SHA256=7d5450cb2d142651b8afa315b5f238efc805dad827d91ba367d8516bc9d49e7a
LIBYAML_VERSION=0.2.5
LIBYAML_SHA256=c40112449f254b9753045925248313e9270efa36d226b22d82d4cc6c43c57f29
LIBFFI_VERSION=3.5.1
LIBFFI_SHA256=d5699fa516968e3a1550e6c902b7441c78856f2603d61bedd0b0662a26655366
ZLIB_VERSION=1.3.1
ZLIB_SHA256=845efc77857d485d91fb3e0b884aaa929368c717ae8186b66fe1ed2495753243
MPL_SHA256=3f3d9e0024b1921b067d6f7f88deb4a60cbe7a78e76c64e3f1d7fc3b779b9d04
CACERT_NAME=cacert-2025-07-15.pem
CACERT_SHA256=7430e90ee0cdca2d0f02b1ece46fbf255d5d0408111f009638e3b892d6ca089c
CACERT_SOURCE=https://raw.githubusercontent.com/mozilla-firefox/firefox/62c6987ec499f95e2bfe3c1e42648126aca406de/security/nss/lib/ckfw/builtins/certdata.txt
CACERT_SOURCE_SHA256=579f336ace2e5717b8ecc06002ce0cce96f70623d188e1999c34b0f77696d3e9
BUILD=4
MAKER_FOLDER=/Users/runner/work/ruby/

. "$(dirname "$0")/../common.sh"

release=$(fetch "$URL" "ruby-$VERSION.macos.tar.gz" "$SHA256")
copying=$(fetch "$LICENCE_URL/COPYING" "ruby-$VERSION-COPYING" "$COPYING_SHA256")
bsdl=$(fetch "$LICENCE_URL/BSDL" "ruby-$VERSION-BSDL" "$BSDL_SHA256")
legal=$(fetch "$LICENCE_URL/LEGAL" "ruby-$VERSION-LEGAL" "$LEGAL_SHA256")
openssl_licence=$(fetch "$RAW/openssl/openssl/openssl-$OPENSSL_VERSION/LICENSE.txt" "openssl-$OPENSSL_VERSION-LICENSE.txt" "$OPENSSL_SHA256")
libyaml_licence=$(fetch "$RAW/yaml/libyaml/$LIBYAML_VERSION/License" "libyaml-$LIBYAML_VERSION-License" "$LIBYAML_SHA256")
libffi_licence=$(fetch "$RAW/libffi/libffi/v$LIBFFI_VERSION/LICENSE" "libffi-$LIBFFI_VERSION-LICENSE" "$LIBFFI_SHA256")
zlib_licence=$(fetch "$RAW/madler/zlib/v$ZLIB_VERSION/LICENSE" "zlib-$ZLIB_VERSION-LICENSE" "$ZLIB_SHA256")
mpl=$(fetch https://www.mozilla.org/media/MPL/2.0/index.txt MPL-2.0.txt "$MPL_SHA256")
src=$WORK/src/ruby-$LINE
stage=$WORK/stage/ruby-$VERSION
rm -rf "$src" "$stage"
mkdir -p "$src"
tar -xf "$release" -C "$src"
mv "$src/ruby-$VERSION" "$stage"
mkdir -p "$stage/LICENSES"
cp "$copying" "$stage/LICENSES/COPYING"
cp "$bsdl" "$stage/LICENSES/BSDL"
cp "$legal" "$stage/LICENSES/LEGAL"
cp "$openssl_licence" "$stage/LICENSES/openssl"
cp "$libyaml_licence" "$stage/LICENSES/libyaml"
cp "$libffi_licence" "$stage/LICENSES/libffi"
cp "$zlib_licence" "$stage/LICENSES/zlib"
[ "$(shasum -a 256 "$stage/libexec/cert.pem" | cut -d' ' -f1)" = "$CACERT_SHA256" ] ||
  { echo "FAIL libexec/cert.pem is another bundle: LICENSES/cacert names the source of $CACERT_NAME"; exit 1; }
{
  cat <<TEXT
libexec/cert.pem is Mozilla's list of certificate authorities, converted to PEM by the curl project ($CACERT_NAME from https://curl.se/docs/caextract.html) and passed on unchanged. It is the Executable Form of Mozilla's file certdata.txt and is distributed under the Mozilla Public License 2.0, whose text follows.

The Source Code Form is certdata.txt, free of charge, at
$CACERT_SOURCE
(SHA-256 $CACERT_SOURCE_SHA256, the value in the header of cert.pem). It is governed by the Mozilla Public License 2.0. The script that made the PEM file from it is curl's scripts/mk-ca-bundle.pl (https://github.com/curl/curl).

TEXT
  cat "$mpl"
} >"$stage/LICENSES/cacert"
for pin in "yaml-0.1 $LIBYAML_VERSION" "libffi $LIBFFI_VERSION" "zlib $ZLIB_VERSION"; do
  grep -q -x "Version: ${pin#* }" "$stage/lib/pkgconfig/${pin% *}.pc" ||
    { echo "FAIL the licence text is of ${pin% *} ${pin#* }, the archive holds another"; exit 1; }
done
sed -i '' -e 's/-I#{portable_include}/-I#{portable_include.gsub(" ", "\\\\ ")}/' \
  -e 's/-L#{portable_lib}/-L#{portable_lib.gsub(" ", "\\\\ ")}/' \
  -e "s/-bundle_loader '\$(BUILTRUBY)'/-bundle_loader \$(BUILTRUBY)/" \
  "$stage"/lib/ruby/*/arm64-darwin*/rbconfig.rb
bad=$(for command in "$stage"/bin/*; do sed -n '1{/^#!/p;q;}' "$command"; done | grep -v -x '#!/bin/sh' || true)
[ -z "$bad" ] || { echo "FAIL a command in bin starts with $bad"; exit 1; }
bad=$("$stage/bin/ruby" --disable-gems -rrbconfig -e 'puts RbConfig::CONFIG.select { |_, value| value.include?(ARGV[0]) }.keys - %w[configure_args RUST_LIB]' "$MAKER_FOLDER")
[ -z "$bad" ] || { echo "FAIL RbConfig looks in the maker's build folder for: $bad"; exit 1; }
if grep -r -q -F "$WORK" "$stage"; then echo "FAIL the build folder's path is in the archive"; exit 1; fi
programs=$(find "$stage" -type f -exec file {} + |
  awk -F': +' '/: +Mach-O .*(executable|shared library|bundle)/ {print $1}')
echo "$programs" | grep -q -x "$stage/bin/ruby" || { echo "FAIL no bin/ruby"; exit 1; }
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
minos=$(vtool -show-build "$stage/bin/ruby" | awk '$1 == "minos" {print $2}')
cat >"$stage/BUILD-INFO.json" <<JSON
{"name": "ruby", "version": "$VERSION", "source": "$URL", "sourceSha256": "$SHA256", "built": "by jdx (jdx/ruby)", "libraries": {"openssl": "$OPENSSL_VERSION", "libyaml": "$LIBYAML_VERSION", "libffi": "$LIBFFI_VERSION", "zlib": "$ZLIB_VERSION"}, "changed": "rbconfig.rb: a space in the folder's path is escaped in the compiler flags", "signedBy": "$signer", "minos": "$minos"}
JSON
echo "ok   checked ($(echo "$programs" | wc -l | tr -d ' ') programs, arm64, system libraries only, signed by $signer, minos $minos)"
pack ruby "$VERSION" "Ruby or BSD-2-Clause, see LICENSES"

run="$WORK/test run ruby-$LINE"
rm -rf "$run"
mkdir -p "$run/home" "$run/ext"
tar -xf "$OUT/ruby-$VERSION-arm64.tar.gz" -C "$run"
home="$run/ruby-$VERSION"
bin="$home/bin"
export HOME="$run/home"
said=$("$bin/ruby" -e 'puts "#{RUBY_VERSION} #{RbConfig::CONFIG["prefix"]}"')
[ "$said" = "$VERSION $home" ] || { echo "FAIL test: ruby says $said"; exit 1; }
openssl=$("$bin/ruby" -e 'require "openssl"; require "zlib"; require "psych"; require "json"; puts OpenSSL::OPENSSL_LIBRARY_VERSION')
case $openssl in "OpenSSL $OPENSSL_VERSION "*) ;; *) echo "FAIL test: the licence text is of OpenSSL $OPENSSL_VERSION, ruby loads $openssl"; exit 1 ;; esac
gem=$("$bin/ruby" "$bin/gem" --version)
bundle=$("$bin/ruby" "$bin/bundle" --version)
places=$("$bin/ruby" "$bin/gem" env)
echo "$places" | grep -q -F "INSTALLATION DIRECTORY: $home/lib/ruby/gems/" || { echo "FAIL test: gem env says $places"; exit 1; }
if echo "$places" | grep -F "$MAKER_FOLDER"; then echo "FAIL test: gem env names the maker's build folder"; exit 1; fi
printf 'require "mkmf"\ncreate_makefile("hello")\n' >"$run/ext/extconf.rb"
cat >"$run/ext/hello.c" <<'C'
#include <ruby.h>
static VALUE hello(VALUE self) { return rb_str_new_cstr("hello from C"); }
void Init_hello(void) { rb_define_global_function("hello_from_c", hello, 0); }
C
step ruby-$LINE-extension /bin/sh -c 'cd "$1" && "$2" extconf.rb && make' _ "$run/ext" "$bin/ruby"
extension=$("$bin/ruby" -I "$run/ext" -e 'require "hello"; puts hello_from_c')
rm -rf "$run"
[ "$extension" = "hello from C" ] || { echo "FAIL test: the extension says $extension"; exit 1; }
echo "ok   test (ruby loads openssl ($openssl), zlib, psych and json, gem $gem and bundle $bundle answer, and mkmf builds a C extension that loads, from a path with a space)"
cat "$OUT/ruby-$VERSION.json"
