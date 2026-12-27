#!/bin/zsh
# Make build/release.noindex/TinyStream.zip: the Mac app, signed with Developer ID and notarised.
# Publishes nothing. Needs a Mac signed in to the team in Xcode (its cloud-managed certificate is
# used) and an App Store Connect API key:
#   TEAM_ID=… API_KEY=<AuthKey_….p8> API_KEY_ID=… API_ISSUER=… scripts/release.sh
set -eu
: $TEAM_ID $API_KEY $API_KEY_ID $API_ISSUER
root=${0:A:h:h} work=${0:A:h:h}/build/release.noindex
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
rm -rf $work && mkdir -p $work
cd $root/app && xcodegen -q
xcodebuild archive -project TinyStream.xcodeproj -scheme TinyStream -configuration Release -quiet \
  -destination generic/platform=macOS -archivePath $work/TinyStream.xcarchive -derivedDataPath $work/dd \
  DEVELOPMENT_TEAM=$TEAM_ID CODE_SIGN_IDENTITY="Apple Development" CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO -allowProvisioningUpdates
cat > $work/export.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>method</key><string>developer-id</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>$TEAM_ID</string>
</dict></plist>
PLIST
xcodebuild -exportArchive -archivePath $work/TinyStream.xcarchive -exportOptionsPlist $work/export.plist \
  -exportPath $work/export -allowProvisioningUpdates -quiet
app=$work/export/TinyStream.app
ditto -c -k --keepParent $app $work/notarize.zip
xcrun notarytool submit $work/notarize.zip --key $API_KEY --key-id $API_KEY_ID --issuer $API_ISSUER --wait
xcrun stapler staple $app
spctl -a -vv $app
ditto -c -k --keepParent $app $work/TinyStream.zip
shasum -a 256 $work/TinyStream.zip
