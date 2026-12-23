#!/bin/sh
VERSION=1.1.1w
URL=https://github.com/openssl/openssl/releases/download/OpenSSL_1_1_1w/openssl-$VERSION.tar.gz
SHA256=cf3098950cb4d853ad95c0841f1f9c6d3dc102dccfcacd521d93925208b76ac8

. "$(dirname "$0")/../../common.sh"

dep_begin openssl11 "$VERSION"
archive=$(fetch "$URL" "openssl-$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-openssl11" --strip-components=1
cd "$WORK/src/dep-openssl11"
step openssl11-configure ./Configure darwin64-arm64-cc --prefix="$DEP" --openssldir=/etc/ssl \
  no-shared no-tests
step openssl11-make make -j"$JOBS"
step openssl11-install make install_sw
rm -rf "$DEP/lib/engines-1.1"
mkdir -p "$DEP/LICENSES"
cp LICENSE "$DEP/LICENSES/openssl11"
dep_done
echo "ok   dep openssl11 $VERSION: static in $DEP (end of life: for PHP 7 only)"
