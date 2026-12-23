#!/bin/sh
VERSION=3.8.14
URL=https://www.gnupg.org/ftp/gcrypt/gnutls/v3.8/gnutls-$VERSION.tar.xz
SHA256=7e2d258071f5db9620aa7ff34259331d004f7beafa3eb18560cfaf60acfbf02a

. "$(dirname "$0")/../../common.sh"

dep nettle libtasn1
dep_begin gnutls "$VERSION"
export PKG_CONFIG_LIBDIR=$DEPS/nettle/lib/pkgconfig:$DEPS/libtasn1/lib/pkgconfig
tools pkg-config
archive=$(fetch "$URL" "gnutls-$VERSION.tar.xz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-gnutls" --strip-components=1
cd "$WORK/src/dep-gnutls"
step gnutls-configure ./configure --prefix="$DEP" --disable-shared --enable-static --with-pic \
  --with-included-unistring --without-p11-kit --without-idn --without-zlib --without-brotli \
  --without-zstd --without-tpm --without-tpm2 --disable-libdane --disable-tools --disable-doc \
  --disable-tests --disable-cxx --disable-nls --disable-rpath \
  --sysconfdir=/etc --with-default-trust-store-file=/etc/ssl/cert.pem \
  GMP_CFLAGS="-I$DEPS/gmp/include" GMP_LIBS="-L$DEPS/gmp/lib -lgmp"
step gnutls-make make -j"$JOBS"
step gnutls-install make install
mkdir -p "$DEP/LICENSES"
cp COPYING.LESSERv2 "$DEP/LICENSES/gnutls"
{
  echo "Parts of the GnuTLS library that carry notices of their own."
  for notice in lib/accelerated/x86/license.txt lib/inih/LICENSE.txt lib/crau/LICENSE; do
    printf '\n%s\n\n' "$notice"
    cat "$notice"
  done
  printf '\n%s\n\n' "lib/nettle/gost"
  sed -n '1,/^ \*\//p' lib/nettle/gost/magma.c
} >"$DEP/LICENSES/gnutls-notices"
dep_done
echo "ok   dep gnutls $VERSION: static library only in $DEP"
