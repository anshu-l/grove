#!/bin/zsh
# Builds the installers into release/ with their checksums: the Mac disk image and two Android builds. Run from anywhere.
# Needs: Command Line Tools, JDK 17 (JAVA_HOME), the Android SDK (ANDROID_HOME), and the release key in
# ~/Grove-signing (or GROVE_SIGNING_DIR). See android/README.md.
set -euo pipefail
ROOT="${0:A:h:h}"
VERSION=$(sed -n 's/.*versionName = "\(.*\)".*/\1/p' "$ROOT/android/app/build.gradle.kts")
[[ -f "${GROVE_SIGNING_DIR:-$HOME/Grove-signing}/signing.properties" ]] || { echo "No release key found. See android/README.md."; exit 1; }
[[ -n "${ANDROID_HOME:-}" || -f "$ROOT/android/local.properties" ]] || { echo "Set ANDROID_HOME."; exit 1; }

OUT="$ROOT/release"
rm -rf "$OUT" && mkdir -p "$OUT"
GROVE_VERSION="${VERSION}" "$ROOT/mac/build.sh"
cp "$ROOT/mac/dist/Grove.dmg" "$OUT/Grove-$VERSION-mac.dmg"
# Two builds of the same app, signed with the same key: the recommended one is not shrunk.
for kind in recommended small; do
  flags=(); [[ $kind == recommended ]] && flags=(-PnoShrink)
  (cd "$ROOT/android" && ./gradlew :app:assembleRelease "${flags[@]}" --max-workers=3 --console=plain)
  cp "$ROOT/android/app/build/outputs/apk/release/app-release.apk" "$OUT/Grove-$VERSION-android-$kind.apk"
done
(cd "$OUT" && shasum -a 256 Grove-$VERSION-* > SHA256SUMS.txt)
ls -lh "$OUT"
