#!/bin/sh
# Compile the Core Image Metal kernels for macOS (tests), iPhone and simulator. The film process
# (Emulsion.ci.metal), its printing kernels on photo paper and for slide film (the sources that include
# it) and the digicam process (Digicam.ci.metal) compile to separate .air files, merged with metal-link
# (metallib -cikernel takes exactly one input) into one metallib per platform. The printing kernels with a
# viewing go into a second one, read only when a stock has a viewing.
# The compiler records the absolute path of the file it is given, even for a relative path or with a prefix map, so
# it is given an #include on standard input: the metallibs then hold no local path and don't depend on where the
# checkout is (MOV-123).
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
kernels="$root/Packages/EmulsionCore/Kernels"
out="$root/Packages/EmulsionCore/Sources/EmulsionCore/Resources/Kernels"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cd "$kernels"
# link <metallib name> <target> <source>...
link() {
  name=$1 target=$2; shift 2
  for source in "$@"; do
    echo "#include \"$source.ci.metal\"" |
      xcrun -sdk "$platform" metal -target "$target" -fcikernel -x metal -c - -o "$tmp/$platform-$source.air"
    set -- "$@" "$tmp/$platform-$source.air"; shift
  done
  xcrun -sdk "$platform" metal-link "$@" -o "$tmp/$platform-$name-linked.air"
  xcrun -sdk "$platform" metallib -cikernel "$tmp/$platform-$name-linked.air" -o "$out/$name-$platform.metallib"
}
for platform in macosx iphoneos iphonesimulator; do
  case "$platform" in
    macosx) target=air64-apple-macos26.0 ;;
    iphoneos) target=air64-apple-ios26.0 ;;
    iphonesimulator) target=air64-apple-ios26.0-simulator ;;
  esac
  link Emulsion "$target" Emulsion ReflectionPrint SlideFilm Digicam
  link EmulsionViewed "$target" ViewedPrint ViewedReflectionPrint ViewedSlideFilm
done
echo "Built Emulsion kernels."
