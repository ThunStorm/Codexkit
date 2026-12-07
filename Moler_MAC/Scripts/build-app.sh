#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")/.."
root="$(pwd -P)"
build="$root/.build"
mkdir -p "$build"
archive="$build/Mole-V1.76.0.tar.gz"
source_sha=a16274ee1bdcc2f62150fd40a41c5bde32780c9070231ed57348b48fb2039301
revision=bea2c13846adee95017f175df1fe44d04ee9a80f
stage="$(mktemp -d "$build/moler-package.XXXXXX")"
trap 'rm -rf -- "$stage"' EXIT

if [[ ! -f "$archive" ]]; then
    curl -fLsS --retry 2 --max-time 90 \
        https://codeload.github.com/tw93/Mole/tar.gz/refs/tags/V1.76.0 \
        -o "$stage/mole.tar.gz"
    printf '%s  %s\n' "$source_sha" "$stage/mole.tar.gz" | shasum -a 256 -c -
    mv "$stage/mole.tar.gz" "$archive"
fi
printf '%s  %s\n' "$source_sha" "$archive" | shasum -a 256 -c -
source_dir="$stage/source"
mkdir "$source_dir"
tar -xzf "$archive" -C "$source_dir" --strip-components=1

go="${MOLER_GO:-go}"
export GOTOOLCHAIN=local MACOSX_DEPLOYMENT_TARGET=14.0
export GOMODCACHE="$build/go-mod" GOCACHE="$build/go-cache"
(
    cd "$source_dir"
    "$go" version
    for command in analyze status; do
        "$go" build -trimpath -ldflags '-X main.Version=1.76.0' \
            -o "bin/${command}-go" "./cmd/$command"
    done
)

swift build -c release
swift_bin="$(swift build -c release --show-bin-path)"
app="$stage/Moler.app"
engine="$app/Contents/Resources/Engine"
mkdir -p "$app/Contents/MacOS" "$engine"
cp Resources/Info.plist "$app/Contents/Info.plist"
cp "$swift_bin/Moler" "$app/Contents/MacOS/Moler"
cp -R "$source_dir/lib" "$engine/lib"
mkdir "$engine/bin"
for resource in analyze.sh analyze-go status.sh status-go uninstall.sh history.sh; do
    cp "$source_dir/bin/$resource" "$engine/bin/"
done
cp "$source_dir/mole" "$source_dir/LICENSE" "$engine/"
cp Engine/selective.sh "$engine/bin/"
cp "$swift_bin/MolerTrash" "$engine/bin/"
printf '%s\n' "$revision" > "$engine/REVISION"
cp Resources/THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
for native in "$engine/bin/"{MolerTrash,analyze-go,status-go}; do
    codesign --force --sign - "$native"
done
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"

bundle="$build/Moler.app"
if [[ -e "$bundle" ]]; then mv "$bundle" "$stage/previous.app"; fi
if ! mv "$app" "$bundle"; then
    if [[ -e "$stage/previous.app" ]]; then mv "$stage/previous.app" "$bundle"; fi
    exit 1
fi
printf '%s\n' "$bundle"
