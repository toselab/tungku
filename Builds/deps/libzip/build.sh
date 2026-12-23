#!/bin/sh
VERSION=1.12.1
URL=https://github.com/nih-at/libzip/releases/download/v$VERSION/libzip-$VERSION.tar.xz
SHA256=c40062022a1963c80573d48f6070792297cecd7c6bffe3aefcac0d8b9bee8913

. "$(dirname "$0")/../../common.sh"

dep_begin libzip "$VERSION"
tools cmake
archive=$(fetch "$URL" "libzip-$VERSION.tar.xz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-libzip" --strip-components=1
cd "$WORK/src/dep-libzip"
step libzip-configure cmake -S . -B build -DCMAKE_INSTALL_PREFIX="$DEP" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local;/opt/local" \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DBUILD_SHARED_LIBS=OFF \
  -DENABLE_BZIP2=OFF -DENABLE_LZMA=OFF -DENABLE_ZSTD=OFF \
  -DENABLE_COMMONCRYPTO=ON -DENABLE_GNUTLS=OFF -DENABLE_MBEDTLS=OFF -DENABLE_OPENSSL=OFF \
  -DBUILD_TOOLS=OFF -DBUILD_REGRESS=OFF -DBUILD_OSSFUZZ=OFF -DBUILD_EXAMPLES=OFF -DBUILD_DOC=OFF
if grep -E '(LIBRARY|INCLUDE|_DIR)[A-Z_]*:' build/CMakeCache.txt | grep -E '/opt/homebrew|/usr/local|/opt/local'; then
  echo "FAIL libzip: cmake found a library outside the SDK"
  exit 1
fi
step libzip-make cmake --build build -j"$JOBS"
step libzip-install cmake --install build
mkdir -p "$DEP/LICENSES"
cp LICENSE "$DEP/LICENSES/libzip"
dep_done
echo "ok   dep libzip $VERSION: static in $DEP, zlib and CommonCrypto from the SDK only"
