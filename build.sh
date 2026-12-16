#!/bin/bash
# 在 macOS 上编译 aiai.m -> aiai.dylib（arm64）
# 需要 Xcode Command Line Tools；签名用 ldid（brew install ldid）
set -e
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
clang -arch arm64 -miphoneos-version-min=12.0 \
  -isysroot "$SDK" -dynamiclib -fobjc-arc \
  -framework UIKit -framework Foundation \
  -o aiai.dylib aiai.m
if command -v ldid >/dev/null 2>&1; then
  ldid -S aiai.dylib
else
  echo "no ldid: brew install ldid"
fi
ls -la aiai.dylib
