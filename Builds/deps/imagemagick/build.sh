#!/bin/sh
VERSION=7.1.2-38
URL=https://download.imagemagick.org/archive/ImageMagick-$VERSION.tar.xz
SHA256=f8d11cc29f1e5d78c4912e4cf74f442f65a8dae3b8b730fec9a26e567d8c683b

. "$(dirname "$0")/../../common.sh"

dep libpng jpeg
dep_begin imagemagick "$VERSION"
tools pkg-config
archive=$(fetch "$URL" "ImageMagick-$VERSION.tar.xz" "$SHA256")
tar -xf "$archive" -C "$WORK/src/dep-imagemagick" --strip-components=1
cd "$WORK/src/dep-imagemagick"
mkdir sdk-pc
sdk_pc() {
  cat >"sdk-pc/$1.pc" <<PC
Name: $1
Description: $1 from the macOS SDK
Version: $(sed -n "s/^#define $2 \"\(.*\)\"/\1/p" "$SDK/usr/include/$3")
Cflags: $4
Libs: $5
PC
}
sdk_pc zlib ZLIB_VERSION zlib.h "" -lz
sdk_pc libxml-2.0 LIBXML_DOTTED_VERSION libxml2/libxml/xmlversion.h "-I$SDK/usr/include/libxml2" -lxml2
export PKG_CONFIG_LIBDIR="$PWD/sdk-pc:$DEPS/libpng/lib/pkgconfig:$DEPS/jpeg/lib/pkgconfig"
step imagemagick-configure ./configure --prefix="$DEP" --disable-shared --enable-static --with-pic \
  --disable-openmp --disable-opencl --disable-docs --enable-zero-configuration \
  --without-magick-plus-plus --without-perl --without-x --without-utilities --without-modules \
  --with-png --with-jpeg --with-zlib --with-bzlib --with-xml \
  --without-zip --without-zstd --without-lzma --without-autotrace --without-dps --without-fftw \
  --without-flif --without-fpx --without-djvu --without-fontconfig --without-freetype \
  --without-raqm --without-gslib --without-gvc --without-dmr --without-heic --without-jbig \
  --without-jxl --without-lcms --without-openjp2 --without-lqr --without-openexr --without-pango \
  --without-raw --without-rsvg --without-tiff --without-uhdr --without-webp --without-wmf \
  BZLIB_LIBS=-lbz2
grep -q "DELEGATES *= bzlib jng jpeg png xml zlib$" "$WORK/logs/imagemagick-configure.log" ||
  { echo "FAIL imagemagick: delegates are not bzlib jng jpeg png xml zlib"; exit 1; }
step imagemagick-make make -j"$JOBS"
step imagemagick-install make install
sed -i '' 's/pkg-config --libs/pkg-config --static --libs/' "$DEP"/bin/Magick*-config
mkdir -p "$DEP/LICENSES"
cp LICENSE.md "$DEP/LICENSES/imagemagick"
cp NOTICE "$DEP/LICENSES/imagemagick-notice"
dep_done
echo "ok   dep imagemagick $VERSION: static in $DEP (bzlib, jpeg, png, xml, zlib)"
