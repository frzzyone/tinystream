#!/bin/zsh
# Build the engine library for an Xcode platform: macosx, iphoneos or iphonesimulator.
set -eu
cd "${0:A:h}"
case $1 in
  macosx) target=aarch64-apple-darwin min=MACOSX_DEPLOYMENT_TARGET=15.0 ;;
  iphoneos) target=aarch64-apple-ios min=IPHONEOS_DEPLOYMENT_TARGET=18.0 ;;
  iphonesimulator) target=aarch64-apple-ios-sim min=IPHONEOS_DEPLOYMENT_TARGET=18.0 ;;
  *) print -u2 "unknown platform: $1"; exit 1 ;;
esac
# A clean environment: Xcode's SDKROOT would break build scripts that run on the Mac.
# The remapped paths keep the builder's folder names out of the app.
env -i HOME="$HOME" PATH="$HOME/.cargo/bin:/usr/bin:/bin:/usr/sbin:/sbin" $min \
  DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}" \
  RUSTFLAGS="--remap-path-prefix=$HOME/.cargo=/cargo --remap-path-prefix=${PWD:h}=/tinystream" \
  cargo +1.100.1 build --release --locked --lib --target $target
mkdir -p lib/$1
cmp -s target/$target/release/libtinystream.a lib/$1/libtinystream.a ||
  cp target/$target/release/libtinystream.a lib/$1/libtinystream.a
