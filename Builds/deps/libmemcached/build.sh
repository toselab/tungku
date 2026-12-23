#!/bin/sh
VERSION=1.2.0
URL=https://github.com/awesomized/libmemcached/archive/refs/tags/$VERSION.tar.gz
SHA256=c42a29e9898ae2827b83d81e9a58ae9fa2889d9e72da79886920ba2d7e67df08

. "$(dirname "$0")/../../common.sh"

dep_begin libmemcached "$VERSION"
tools cmake
archive=$(fetch "$URL" "libmemcached-$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-libmemcached" --strip-components=1
cd "$WORK/src/dep-libmemcached"
step libmemcached-configure cmake -S . -B build -DCMAKE_INSTALL_PREFIX="$DEP" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local;/opt/local" \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DBUILD_SHARED_LIBS=OFF \
  -DENABLE_SASL=OFF -DENABLE_OPENSSL_CRYPTO=OFF -DENABLE_DTRACE=OFF -DENABLE_MEMASLAP=OFF \
  -DBUILD_TESTING=OFF -DBUILD_DOCS=OFF
if grep -E '(LIBRARY|INCLUDE|_DIR)[A-Z_]*:' build/CMakeCache.txt | grep -E '/opt/homebrew|/usr/local|/opt/local'; then
  echo "FAIL libmemcached: cmake found a library outside the SDK"
  exit 1
fi
step libmemcached-make cmake --build build -j"$JOBS" \
  --target libmemcached libmemcachedutil libmemcachedprotocol libhashkit p9y
step libmemcached-install-lib cmake --install build --component lib
step libmemcached-install-dev cmake --install build --component dev
mkdir -p "$DEP/LICENSES"
cp LICENSE "$DEP/LICENSES/libmemcached"
dep_done
echo "ok   dep libmemcached $VERSION: static in $DEP, no SASL, no client programs"
