#!/bin/zsh
# Make build/release.noindex/Tinystream.zip: the Mac app, signed with Developer ID and notarised.
# Publishes nothing. Needs a Mac signed in to the team in Xcode (its cloud-managed certificate is
# used) and an App Store Connect API key:
#   TEAM_ID=… API_KEY=<AuthKey_….p8> API_KEY_ID=… API_ISSUER=… scripts/release.sh
set -eu
: $TEAM_ID $API_KEY $API_KEY_ID $API_ISSUER
# On a locked Mac xcodebuild can't read Xcode's Apple login, and drops the account from Xcode.
if ioreg -n Root -d1 | grep -q '"CGSSessionScreenIsLocked"=Yes'; then echo "Unlock the Mac first" >&2; exit 1; fi
defaults read com.apple.dt.Xcode DVTDeveloperAccountManagerAppleIDLists 2>/dev/null | grep -q identifier ||
    { echo "Sign in to Xcode first (Settings > Accounts)" >&2; exit 1; }
root=${0:A:h:h} work=${0:A:h:h}/build/release.noindex
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
rm -rf $work && mkdir -p $work
cd $root/app && xcodegen -q
xcodebuild archive -project Tinystream.xcodeproj -scheme Tinystream -configuration Release -quiet \
  -destination generic/platform=macOS -archivePath $work/Tinystream.xcarchive -derivedDataPath $work/dd \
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
xcodebuild -exportArchive -archivePath $work/Tinystream.xcarchive -exportOptionsPlist $work/export.plist \
  -exportPath $work/export -allowProvisioningUpdates -quiet
app=$work/export/Tinystream.app
ditto -c -k --keepParent $app $work/notarize.zip
xcrun notarytool submit $work/notarize.zip --key $API_KEY --key-id $API_KEY_ID --issuer $API_ISSUER --wait
xcrun stapler staple $app
spctl -a -vv $app
ditto -c -k --keepParent $app $work/Tinystream.zip
shasum -a 256 $work/Tinystream.zip
