#!/bin/sh
VERSION=19.0
URL=https://ftp.postgresql.org/pub/source/v$VERSION/postgresql-$VERSION.tar.bz2
SHA256=a89fd70efbad6a08c7dbed8d4872e3af30170d9e5ca9dc7906523be95b4e692d

. "$(dirname "$0")/../../common.sh"

OPENSSL=${OPENSSL:-openssl}
NAME=${NAME:-libpq}
dep "$OPENSSL"
dep_begin "$NAME" "$VERSION"
archive=$(fetch "$URL" "postgresql-$VERSION.tar.bz2" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-$NAME" --strip-components=1
cd "$WORK/src/dep-$NAME"
step libpq-configure ./configure --prefix="$DEP" --without-readline --without-icu --with-ssl=openssl \
  --with-includes="$DEPS/$OPENSSL/include" --with-libraries="$DEPS/$OPENSSL/lib"
for part in src/include src/common src/port; do
  step libpq-make-$(basename $part) make -j"$JOBS" -C $part
  step libpq-install-$(basename $part) make -C $part install
done
step libpq-make make -j"$JOBS" -C src/interfaces/libpq all-static-lib libpq.pc
step libpq-install make -C src/interfaces/libpq install-lib-static install-lib-pc
sed -i '' 's/-lpgcommon -lpgport/-lpgcommon_shlib -lpgport_shlib/' "$DEP/lib/pkgconfig/libpq.pc"
cp src/interfaces/libpq/libpq-fe.h src/interfaces/libpq/libpq-events.h "$DEP/include/"
mkdir -p "$DEP/LICENSES"
cp COPYRIGHT "$DEP/LICENSES/libpq"
dep_done
echo "ok   dep $NAME $VERSION: static client library in $DEP"
