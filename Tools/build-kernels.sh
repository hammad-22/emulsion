#!/bin/sh
# Compile the Core Image Metal kernels for macOS (tests), iPhone and simulator. The film process
# (Emulsion.ci.metal), its printing kernels on photo paper, for slide film and with a viewing
# (the sources that include it) and the digicam process (Digicam.ci.metal) compile to separate .air files,
# merged with metal-link (metallib -cikernel takes exactly one input) into one metallib per platform.
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
kernels="$root/Packages/EmulsionCore/Kernels"
out="$root/Packages/EmulsionCore/Sources/EmulsionCore/Resources/Kernels"
sources="Emulsion ReflectionPrint SlideFilm ViewedPrint ViewedReflectionPrint ViewedSlideFilm Digicam"
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
for platform in macosx iphoneos iphonesimulator; do
  case "$platform" in
    macosx) target=air64-apple-macos26.0 ;;
    iphoneos) target=air64-apple-ios26.0 ;;
    iphonesimulator) target=air64-apple-ios26.0-simulator ;;
  esac
  for source in $sources; do
    xcrun -sdk "$platform" metal -target "$target" -fcikernel -c "$kernels/$source.ci.metal" -o "$tmp/$platform-$source.air"
  done
  set --
  for source in $sources; do set -- "$@" "$tmp/$platform-$source.air"; done
  xcrun -sdk "$platform" metal-link "$@" -o "$tmp/$platform.air"
  xcrun -sdk "$platform" metallib -cikernel "$tmp/$platform.air" -o "$out/Emulsion-$platform.metallib"
done
echo "Built Emulsion kernels."
