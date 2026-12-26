#!/bin/sh
VERSION=3.15.3
URL=https://storage.googleapis.com/aom-releases/libaom-$VERSION.tar.gz
SHA256=12c01dc731ed7b5a999e28120b45bf58a002ba3435a4ba2cfbc1e084a27c9c04

. "$(dirname "$0")/../../common.sh"

dep_begin libaom "$VERSION"
tools cmake pkg-config
archive=$(fetch "$URL" "libaom-$VERSION.tar.gz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-libaom" --strip-components=1
cd "$WORK/src/dep-libaom"
step libaom-configure cmake -S . -B out -DCMAKE_INSTALL_PREFIX="$DEP" -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_IGNORE_PREFIX_PATH="/opt/homebrew;/usr/local;/opt/local" -DBUILD_SHARED_LIBS=OFF \
  -DCMAKE_POSITION_INDEPENDENT_CODE=ON -DCONFIG_PIC=1 -DCONFIG_WEBM_IO=0 -DCONFIG_LIBYUV=0 \
  -DENABLE_APPS=OFF -DENABLE_DOCS=OFF -DENABLE_EXAMPLES=OFF -DENABLE_TESTDATA=OFF \
  -DENABLE_TESTS=OFF -DENABLE_TOOLS=OFF
step libaom-make cmake --build out -j"$JOBS"
step libaom-install cmake --install out
mkdir -p "$DEP/LICENSES"
cp LICENSE "$DEP/LICENSES/libaom"
cp PATENTS "$DEP/LICENSES/libaom-patents"
cp third_party/fastfeat/LICENSE "$DEP/LICENSES/libaom-fastfeat"
cp third_party/vector/LICENSE "$DEP/LICENSES/libaom-vector"
dep_done
echo "ok   dep libaom $VERSION: static in $DEP (encoder and decoder)"
