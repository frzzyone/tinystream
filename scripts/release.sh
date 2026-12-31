#!/bin/zsh
# Make build/release.noindex/Tinystream.zip: the Mac app, signed with Developer ID and notarised.
# Publishes nothing. Works on a locked Mac and without an Apple login in Xcode. Needs a Developer ID
# Application certificate and an App Store Connect API key for the notarisation. If the certificate is
# in a keychain of its own, unlock that first and name it with KEYCHAIN=…
#   API_KEY=<AuthKey_….p8> API_KEY_ID=… API_ISSUER=… scripts/release.sh
set -eu
: $API_KEY $API_KEY_ID $API_ISSUER
identity=${IDENTITY:-Developer ID Application}
root=${0:A:h:h} work=${0:A:h:h}/build/release.noindex
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}
rm -rf $work && mkdir -p $work
cd $root/app && xcodegen -q
# Xcode's own settings stay out of reach: on a locked Mac xcodebuild can't read the Apple login in them and drops it.
CFFIXED_USER_HOME=$work/home xcodebuild archive -project Tinystream.xcodeproj -scheme Tinystream -configuration Release -quiet \
  -destination generic/platform=macOS -derivedDataPath $work/dd -archivePath $work/Tinystream.xcarchive \
  CODE_SIGNING_ALLOWED=NO HOME=$HOME
app=$work/Tinystream.app
ditto $work/Tinystream.xcarchive/Products/Applications/Tinystream.app $app
codesign --force --options runtime --timestamp ${KEYCHAIN:+--keychain} ${KEYCHAIN:-} --sign $identity $app
[ ${SIGN_ONLY:-} ] && exit
ditto -c -k --keepParent $app $work/notarize.zip
xcrun notarytool submit $work/notarize.zip --key $API_KEY --key-id $API_KEY_ID --issuer $API_ISSUER --wait
xcrun stapler staple $app
spctl -a -vv $app
ditto -c -k --keepParent $app $work/Tinystream.zip
shasum -a 256 $work/Tinystream.zip
# To publish it, then have Homebrew pick it up at once (its own timed run does so within about half a day):
#   gh release create v<version> build/release.noindex/Tinystream.zip -R frzzyone/tinystream --title "Tinystream <version>" --notes "…"
#   gh workflow run update-casks.yml -R frzzyone/homebrew-tap
