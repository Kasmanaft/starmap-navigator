#!/bin/zsh
# Makes "build/Starmap Navigator.app" with everything in it. It then starts from the Finder, also on a Mac without Blood.
# tools/bundle.sh zip   also packs it for a release.
set -eu
cd "${0:A:h}/.."
version=$(sed -n 's/^ *version: "\(.*\)"$/\1/p' app/package.blood)
blood=${BLOOD:-$(command -v blood || echo ~/.blood/bin/blood)}
# Blood looks in /usr/local first, where an old Intel LLVM can be in the way.
[[ -n ${BLOOD_LIBLLVM:-} ]] || for lib in /opt/homebrew/opt/llvm@20/lib/libLLVM.dylib(N); do export BLOOD_LIBLLVM=$lib; done

app="build/Starmap Navigator.app"
inside="$app/Contents/Resources"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$inside/data"
(cd app && $blood build starmap_navigator.main --release -o "../$app/Contents/MacOS/StarmapNavigator")
# The files of the data stay apart, as their licences want.
cp data/stars.csv data/names.csv data/planets.csv data/README.md "$inside/data/"
cp -R fonts LICENSES "$inside/"
cp LICENSE "$inside/LICENSES/MIT-Starmap-Navigator.txt"
cp tools/icon.icns "$inside/"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>StarmapNavigator</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>CFBundleIdentifier</key><string>io.github.starmap-navigator</string>
<key>CFBundleName</key><string>Starmap Navigator</string>
<key>CFBundleDisplayName</key><string>Starmap Navigator</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$version</string>
<key>CFBundleDevelopmentRegion</key><string>en_CA</string>
<key>LSApplicationCategoryType</key><string>public.app-category.education</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
xattr -cr "$app"
# Without a paid Apple account, the signature only says that nothing was changed.
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Built $app"
if [[ ${1:-} == zip ]]; then
    zip="build/Starmap-Navigator-$version.zip"
    rm -f "$zip"
    ditto -c -k --keepParent "$app" "$zip"
    echo "Packed $zip"
fi
