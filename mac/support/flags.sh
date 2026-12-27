# Sourced by build.sh and check.sh with ROOT set. Sets FLAGS for `swift build`.
#
# Command Line Tools that were updated in place can keep two leftovers that break every Swift build.
# We steer the compiler around them from inside .build and never touch system files. Clean installs skip both.
FLAGS=(-j 4)
PLAIN=() # the same for a bare swiftc
_dev="$(xcode-select -p)"
mkdir -p "$ROOT/.build"

# 1. SwiftBridging defined twice.
_inc="$_dev/usr/include/swift"
if [ -f "$_inc/module.modulemap" ] && [ -f "$_inc/bridging.modulemap" ]; then
  : > "$ROOT/.build/empty.modulemap"
  printf '{"version":0,"case-sensitive":"false","roots":[{"name":"%s","type":"file","external-contents":"%s"}]}\n' \
    "$_inc/module.modulemap" "$ROOT/.build/empty.modulemap" > "$ROOT/.build/overlay.yaml"
  FLAGS+=(-Xswiftc -vfsoverlay -Xswiftc "$ROOT/.build/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$ROOT/.build/overlay.yaml")
  PLAIN=(-vfsoverlay "$ROOT/.build/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$ROOT/.build/overlay.yaml")
fi

# 2. An old private interface for Package.swift, newer than which the library has moved on.
_api="$_dev/usr/lib/swift/pm/ManifestAPI"
_mod="$_api/PackageDescription.swiftmodule/$(uname -m)-apple-macos"
if [ -f "$_mod.private.swiftinterface" ] && [ "$_mod.swiftinterface" -nt "$_mod.private.swiftinterface" ]; then
  _lib="$ROOT/.build/pmlib/ManifestAPI"
  mkdir -p "$_lib/PackageDescription.swiftmodule"
  ln -sf "$_api/libPackageDescription.dylib" "$_lib/"
  for f in "$_api"/PackageDescription.swiftmodule/*; do
    case "$f" in *.private.swiftinterface) ;; *) ln -sf "$f" "$_lib/PackageDescription.swiftmodule/" ;; esac
  done
  export SWIFTPM_CUSTOM_LIBS_DIR="$ROOT/.build/pmlib"
fi
