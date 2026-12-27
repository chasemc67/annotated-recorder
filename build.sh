#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="Annotated Recorder.app"
mkdir -p .build/modules "$app/Contents/MacOS" Recordings
flags=(-swift-version 5 -target "$(uname -m)-apple-macosx15.0" -module-cache-path "$PWD/.build/modules" -O)
swiftc "${flags[@]}" Sources/*.swift -o ".build/Recorder"
mkdir -p .build/Recorder.iconset "$app/Contents/Resources"
swiftc -module-cache-path "$PWD/.build/modules" Tools/Icon.swift -o .build/icon
.build/icon
iconutil -c icns .build/Recorder.iconset -o "$app/Contents/Resources/Recorder.icns"
cp .build/Recorder "$app/Contents/MacOS/Recorder"
cp Info.plist "$app/Contents/"
codesign --force --sign - --identifier local.chase.AnnotatedRecorder "$app"
if [[ ${1:-} == test ]]; then
  swiftc "${flags[@]}" Sources/Media.swift Sources/Overlay.swift Tests/main.swift -o .build/test
  .build/test
fi
