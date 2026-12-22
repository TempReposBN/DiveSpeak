#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
build="$(mktemp -d "${TMPDIR:-/tmp}/DiveSpeak.XXXXXXXX")"
trap 'rm -rf "$build"' EXIT
flags=(-target "$(uname -m)-apple-macosx14" -module-cache-path "${SWIFT_MODULE_CACHE_PATH:-$build/cache}")

# Some Command Line Tools installations contain two maps for SwiftBridging.
# Ignore only the duplicate for this compile, leaving the SDK unchanged.
maps="$(dirname "$(xcrun --find swiftc)")/../include/swift"
if [[ -f "$maps/bridging.modulemap" && -f "$maps/module.modulemap" ]] &&
   grep -q 'module SwiftBridging {' "$maps/module.modulemap" &&
   grep -q 'module SwiftBridging {' "$maps/bridging.modulemap"; then
    maps="$(cd "$maps" && pwd -P)"
    touch "$build/empty"
    printf '{"version":0,"roots":[{"type":"file","name":"%s/module.modulemap","external-contents":"%s/empty"}]}' "$maps" "$build" > "$build/overlay.json"
    flags+=(-vfsoverlay "$build/overlay.json")
fi

if [[ ${1:-} == --test-bridge ]]; then
    cp BridgeTests.swift "$build/main.swift"
    swiftc "${flags[@]}" Speech.swift Kokoro.swift MandarinSetup.swift "$build/main.swift" -o "$build/bridge-tests"
    # /usr/bin/python3 is an xcrun shim and cannot be linked as .venv/bin/python.
    "$build/bridge-tests" "$(python3 -I -B -c 'import sys; print(sys.executable)')"
    exit
fi

if [[ ${1:-} == --test ]]; then
    cp Tests.swift "$build/main.swift"
    swiftc "${flags[@]}" Speech.swift Kokoro.swift PanelLayout.swift "$build/main.swift" -o "$build/speech-tests"
    shift
    "$build/speech-tests" "$@"
    exit
fi

if [[ ${1:-} == --test-reader ]]; then
    swiftc "${flags[@]}" ReplyDetector.swift DetectorTests.swift -o "$build/detector-tests"
    "$build/detector-tests"
    swiftc "${flags[@]}" ReplyOCR.swift OCRTests.swift -o "$build/ocr-tests"
    "$build/ocr-tests"
    swiftc "${flags[@]}" -O AutoRead.swift ReplyDetector.swift ReplyOCR.swift Speech.swift Kokoro.swift QueueTests.swift -o "$build/queue-tests"
    "$build/queue-tests"
    exit
fi

if [[ $# -gt 0 ]]; then
    echo "Usage: $0 [--test [output.wav [zh]] | --test-bridge | --test-reader]" >&2
    exit 2
fi

destination=../build/DiveSpeak.app
if [[ -L ../build || -L "$destination" ]]; then
    echo "Refusing to build into a symbolic link: $destination" >&2
    exit 1
fi
mkdir -p ../build
if [[ -e "$destination" ]]; then
    bundleID=$(plutil -extract CFBundleIdentifier raw -o - Info.plist)
    if [[ ! -f "$destination/Contents/Info.plist" ]] ||
       [[ $(plutil -extract CFBundleIdentifier raw -o - "$destination/Contents/Info.plist") != "$bundleID" ]]; then
        echo "Move the unrelated or incomplete bundle at $destination before building." >&2
        exit 1
    fi
fi

app="$build/DiveSpeak.app"
mkdir -p "$app/Contents/"{MacOS,Resources}
swiftc "${flags[@]}" -O DiveSpeak.swift VoiceOrb.swift PanelLayout.swift PanelWindow.swift ReplyEditor.swift PlaybackLine.swift AutoRead.swift ReplyOCR.swift ReplyDetector.swift Speech.swift Kokoro.swift MandarinSetup.swift -o "$app/Contents/MacOS/DiveSpeak"
cp kokoro_worker.py mandarin_setup.py "$app/Contents/Resources/"
swiftc "${flags[@]}" Icon.swift -o "$build/Icon"
"$build/Icon" "$app/Contents/Resources/DiveSpeak.icns"
cp Info.plist "$app/Contents/"
cp "../Skydive instructions.txt" "$app/Contents/Resources/"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
# Verify a fresh copy on the destination volume. Never merge into an older app.
stage=$(mktemp -d ../build/.DiveSpeak.XXXXXXXX)
trap 'rm -rf "$build" "$stage/DiveSpeak.app"; rmdir "$stage" 2>/dev/null || true' EXIT
ditto --noextattr --norsrc "$app" "$stage/DiveSpeak.app"
codesign --verify "$stage/DiveSpeak.app"
if [[ -d "$destination" ]]; then
    mv "$destination" "$stage/previous.app"
fi
if ! mv "$stage/DiveSpeak.app" "$destination"; then
    if [[ -d "$stage/previous.app" ]]; then
        mv "$stage/previous.app" "$destination"
    fi
    exit 1
fi
if [[ -d "$stage/previous.app" ]]; then
    rm -rf "$stage/previous.app"
fi
echo "Built build/DiveSpeak.app"
