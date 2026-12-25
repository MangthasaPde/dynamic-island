#!/bin/zsh
# Builds build/Dynamic Island.app (./build.sh test runs the tests, ./build.sh look also pictures every state)
set -e
cd "${0:A:h}"
mkdir -p build
flags=(-swift-version 5 -target arm64-apple-macos14.4)

# Some Command Line Tools installs contain two copies of the SwiftBridging
# module, which breaks every build. Hide one copy from the compiler.
inc=/Library/Developer/CommandLineTools/usr/include/swift
if [[ "$(xcode-select -p)" == *CommandLineTools* && -f $inc/module.modulemap && -f $inc/bridging.modulemap ]]; then
  : > build/empty.modulemap
  print -r -- "{\"version\":0,\"case-sensitive\":\"false\",\"roots\":[{\"type\":\"file\",\"name\":\"$inc/module.modulemap\",\"external-contents\":\"$PWD/build/empty.modulemap\"}]}" > build/overlay.yaml
  flags+=(-vfsoverlay build/overlay.yaml)
fi

if [[ "$1" == test || "$1" == look || "$1" == screenshots || "$1" == icon ]]; then
  swiftc $flags Tests/*.swift ${(f)"$(ls Sources/*.swift | grep -v main.swift)"} -o build/tests
  if [[ "$1" == screenshots || "$1" == icon ]]; then exec ./build/tests $1; fi
  # Tests and pictures do not depend on each other, so they run together.
  if [[ "$1" == look ]]; then ./build/tests pictures & fi
  code=0; ./build/tests || code=$?
  wait
  exit $code
fi

app="build/Dynamic Island.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
swiftc $flags -O -whole-module-optimization Sources/*.swift -o "$app/Contents/MacOS/DynamicIsland"
cp Info.plist "$app/Contents/Info.plist"
cp AppIcon.icns "$app/Contents/Resources/"

# A real signing identity keeps the macOS permissions valid between builds.
id=$(security find-identity -v -p codesigning | awk '/^ *1\)/{print $2}')
if [[ -z "$id" ]] || ! perl -e 'alarm 25; exec @ARGV' codesign --force --sign "$id" "$app"; then
  echo "Using an ad-hoc signature: permissions must be granted again after each build."
  codesign --force --sign - "$app"
fi
echo "Built $PWD/$app"
