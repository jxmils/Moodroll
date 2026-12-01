#!/bin/bash
# Checks Moodroll without Xcode (Command Line Tools are enough on an Apple Silicon Mac):
#   1. type-checks the iOS app against the iOS SDK (as Mac Catalyst),
#   2. lints the project, Info.plist and asset catalog,
#   3. runs the self-test against the real app model and renders the app icon,
#   4. renders the app's screens to PNGs with sample data.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=${1:-build/check}
mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
TMP=$(mktemp -d "$OUT/.checks.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
SDK=$(xcrun --show-sdk-path)

# The Command Line Tools ship two module maps that both define SwiftBridging; hide the stale one.
FLAGS=()
if [[ -f /Library/Developer/CommandLineTools/usr/include/swift/module.modulemap && -f /Library/Developer/CommandLineTools/usr/include/swift/bridging.modulemap ]]; then
  : > "$TMP/empty.modulemap"
  cat > "$TMP/overlay.yaml" <<YAML
{"version":0,"case-sensitive":"false","roots":[{"type":"directory","name":"/Library/Developer/CommandLineTools/usr/include/swift","contents":[{"type":"file","name":"module.modulemap","external-contents":"$TMP/empty.modulemap"}]}]}
YAML
  FLAGS+=(-vfsoverlay "$TMP/overlay.yaml" -Xcc -ivfsoverlay -Xcc "$TMP/overlay.yaml")
fi
IOS=(-sdk "$SDK" -target arm64-apple-ios18.0-macabi -swift-version 5 -parse-as-library -whole-module-optimization
     -Fsystem "$SDK/System/iOSSupport/System/Library/Frameworks" -I "$SDK/System/iOSSupport/usr/lib/swift")
APP=$(find Moodroll -name '*.swift' | sort)
LIB=$(find Moodroll -name '*.swift' ! -name MoodrollApp.swift | sort)

echo '== App type-check (iOS 18 SDK)'
swiftc -typecheck "${IOS[@]}" ${FLAGS[@]+"${FLAGS[@]}"} -warnings-as-errors -module-name Moodroll $APP

echo '== Project files'
plutil -lint Moodroll.xcodeproj/project.pbxproj Moodroll/Info.plist Moodroll.xcodeproj/xcshareddata/xcschemes/Moodroll.xcscheme >/dev/null 2>&1 || \
  plutil -lint Moodroll.xcodeproj/project.pbxproj Moodroll/Info.plist
xmllint --noout Moodroll.xcodeproj/xcshareddata/xcschemes/Moodroll.xcscheme
for json in $(find Moodroll/Assets.xcassets -name Contents.json); do python3 -m json.tool "$json" >/dev/null; done
python3 - <<'PY'
import re, sys, plistlib
pbx = open("Moodroll.xcodeproj/project.pbxproj").read()
info = plistlib.load(open("Moodroll/Info.plist", "rb"))
scheme = open("Moodroll.xcodeproj/xcshareddata/xcschemes/Moodroll.xcscheme").read()
ok = True
target = re.search(r"(\w{24}) /\* Moodroll \*/ = \{\s*isa = PBXNativeTarget", pbx)
if not target or target.group(1) not in scheme:
    print("scheme does not point at the Moodroll target"); ok = False
for key in ["NSPhotoLibraryUsageDescription", "NSPhotoLibraryAddUsageDescription", "LSApplicationQueriesSchemes", "UILaunchScreen"]:
    if key not in info: print(f"Info.plist is missing {key}"); ok = False
if "instagram" not in info.get("LSApplicationQueriesSchemes", []): print("instagram scheme not declared"); ok = False
for setting in ["IPHONEOS_DEPLOYMENT_TARGET = 18.0", "SDKROOT = iphoneos", 'PRODUCT_BUNDLE_IDENTIFIER = "$(MOODROLL_ID_PREFIX).Moodroll"', "INFOPLIST_FILE = Moodroll/Info.plist"]:
    if setting not in pbx: print(f"project is missing {setting}"); ok = False
mains = [f for f in __import__("glob").glob("Moodroll/**/*.swift", recursive=True) if re.search(r"^@main", open(f).read(), re.M)]
if len(mains) != 1: print(f"expected one @main, found {mains}"); ok = False
sys.exit(0 if ok else 1)
PY
echo 'ok'

echo '== Self-test'
swiftc "${IOS[@]}" ${FLAGS[@]+"${FLAGS[@]}"} -module-name MoodrollSelfTest $LIB Tools/Support/*.swift Tools/selftest/main.swift -o "$TMP/selftest"
"$TMP/selftest" "$OUT"
cp "$OUT/AppIcon.png" Moodroll/Assets.xcassets/AppIcon.appiconset/AppIcon.png
sips -g hasAlpha Moodroll/Assets.xcassets/AppIcon.appiconset/AppIcon.png | grep -q 'hasAlpha: no'

echo '== Screens (Mac Catalyst render)'
swiftc "${IOS[@]}" ${FLAGS[@]+"${FLAGS[@]}"} -module-name MoodrollScreens $LIB Tools/Support/*.swift Tools/screens/main.swift -o "$TMP/screens"
"$TMP/screens" "$OUT"
test -s "$OUT/screens.png"
echo 'CHECKS PASSED'
