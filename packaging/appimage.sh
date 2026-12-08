#!/usr/bin/env bash
# Builds the app and snakekeysctl and packages them as an AppImage. Used by .github/workflows/release.yml and by hand:
#   packaging/appimage.sh [output folder]      default: .build/appimage
# VERSION names the file and the desktop entry; default: the VERSION file.
#
# The AppImage's usr/bin has the two programs, with the app's UI bundle in snakekeys-ui/ beside them; usr/lib has the
# host library and the Swift runtime. The system provides the graphics, font and D-Bus libraries. Two libraries the
# host library needs newer than some systems have, wayland-client and HarfBuzz, are in usr/lib/fallback: each is used
# only where the system's lacks the function the host library needs of it.
# The glibc a system needs is that of the machine building: release builds come from Ubuntu 22.04.
# The udev rule cannot travel in an AppImage: see packaging/70-snakekeys.rules.
#
# Needs: what SnakekeysApp/build.sh needs, patchelf, objdump, curl, and file.
set -euo pipefail
repo=$(cd "$(dirname "$0")/.." && pwd)
out=$(realpath -m "${1:-$repo/.build/appimage}")
cd "$repo"
version=${VERSION:-$(tr -d '[:space:]' < VERSION)}
appdir="$out/AppDir"
tools="$repo/.build/tools"

# appimagetool and the runtime it puts in front of the AppImage, both pinned
appimagetool_url=https://github.com/AppImage/appimagetool/releases/download/1.9.1/appimagetool-x86_64.AppImage
appimagetool_sha=ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0
runtime_url=https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-x86_64
runtime_sha=2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d

# The libraries with a fallback copy, each with a function an older one lacks.
fallbacks="libwayland-client.so.0:wl_proxy_get_display libharfbuzz.so.0:hb_style_get_value"

fail() {
    echo "appimage.sh: $*" >&2
    exit 1
}

# The downloaded tool `$3`, checked: url sha256 name.
tool() {
    local file="$tools/$3"
    if ! echo "$2  $file" | sha256sum -c --status 2>/dev/null; then
        mkdir -p "$tools"
        curl -fsSL --retry 3 --max-time 600 -o "$file" "$1" </dev/null
        echo "$2  $file" | sha256sum -c --status || fail "$3 is not the pinned download"
    fi
    chmod +x "$file"
}

# The path the loader resolves library `$2` of program `$1` to. (awk reads to the end: leaving early would end ldd with a
# broken pipe, which pipefail makes the script's own failure.)
resolved() { ldd "$1" | awk -v name="$2" '$1 == name && $2 == "=>" { print $3 }'; }

copy_app() {
    install -Dm755 "$1" "$appdir/usr/bin/snakekeys"
    install -Dm755 "$2" "$appdir/usr/bin/snakekeysctl"
    strip --strip-debug "$appdir/usr/bin/snakekeys" "$appdir/usr/bin/snakekeysctl"
    install -Dm644 SnakekeysApp/UI/snakekeys.bundle.json "$appdir/usr/bin/snakekeys-ui/snakekeys.bundle.json"
    install -Dm644 SnakekeysApp/UI/assets/icon/snakekeys.svg "$appdir/usr/bin/snakekeys-ui/assets/icon/snakekeys.svg"
    install -Dm644 -t "$appdir/usr/share/licenses/snakekeys" LICENSE THIRD-PARTY-NOTICES.md
    install -Dm644 -t "$appdir/usr/share/snakekeys" packaging/70-snakekeys.rules
}

# The host library and every Swift runtime library the program loads, and the fallback copies.
copy_libraries() {
    local program=$1 ctl=$2 swift_dir host name path entry
    swift_dir=$(dirname "$(resolved "$program" libswiftCore.so)")
    host=$(resolved "$program" libooidget_app.so)
    [ -f "$host" ] && [ -f "$swift_dir/libswiftCore.so" ] || fail "the program's libraries do not resolve"
    mkdir -p "$appdir/usr/lib"
    cp -L "$host" "$appdir/usr/lib/"
    while read -r name path; do
        if [ "$(dirname "$path")" = "$swift_dir" ]; then cp -L "$path" "$appdir/usr/lib/$name"; fi
    done < <({ ldd "$program"; ldd "$ctl"; } | awk '$2 == "=>" { print $1, $3 }')

    for entry in $fallbacks; do
        name=${entry%:*}
        path=$(resolved "$host" "$name")
        grep -q "${entry#*:}" "$path" || fail "$path has no ${entry#*:}: too old"
        install -Dm755 "$path" "$appdir/usr/lib/fallback/$name/$name"
    done

    # (CMake installs a shared library without the execute bit on Debian and Ubuntu, and AppRun's ldd warns of it)
    chmod 755 "$appdir"/usr/lib/*.so*

    # no path of the building machine is searched for a library
    patchelf --set-rpath '$ORIGIN/../lib' "$appdir/usr/bin/snakekeys" "$appdir/usr/bin/snakekeysctl"
    for path in "$appdir"/usr/lib/*.so*; do
        [ "$(patchelf --print-rpath "$path")" = '$ORIGIN' ] || patchelf --set-rpath '$ORIGIN' "$path"
    done
}

write_desktop_files() {
    local entry="$appdir/usr/share/applications/snakekeys.desktop"
    mkdir -p "$(dirname "$entry")"
    printf '%s\n' "[Desktop Entry]" "Type=Application" "Name=Snakekeys" \
        "Comment=Settings for Razer analog keyboards" "Exec=snakekeys" "Icon=snakekeys" \
        "Terminal=false" "Categories=Settings;HardwareSettings;" "StartupWMClass=snakekeys" \
        "X-AppImage-Version=$version" >"$entry"
    ln -s usr/share/applications/snakekeys.desktop "$appdir/snakekeys.desktop"
    install -Dm644 SnakekeysApp/UI/assets/icon/snakekeys.svg "$appdir/usr/share/icons/hicolor/scalable/apps/snakekeys.svg"
    install -Dm644 SnakekeysApp/UI/assets/icon/snakekeys.svg "$appdir/snakekeys.svg"
    ln -s snakekeys.svg "$appdir/.DirIcon"
    {
        printf '#!/bin/sh\nfallbacks="%s"\n' "$fallbacks"
        cat <<'EOF'
here=$(dirname "$(readlink -f "$0")")
export APPDIR="$here"
# "ctl <command>" runs the command-line tool, which needs none of the desktop libraries below
if [ "${1:-}" = ctl ]; then shift; exec "$here/usr/bin/snakekeysctl" "$@"; fi
# A system whose library lacks the function the app needs gets the copy here. A newer system keeps its own, which its
# graphics drivers and other libraries are built against.
loads=$(ldd "$here/usr/lib/libooidget_app.so")
for entry in $fallbacks; do
    name=${entry%:*}
    system=$(printf '%s\n' "$loads" | awk -v name="$name" '$1 == name { print $3; exit }')
    if ! { [ -f "$system" ] && grep -q "${entry#*:}" "$system"; }; then
        LD_LIBRARY_PATH="$here/usr/lib/fallback/$name${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
        export LD_LIBRARY_PATH
    fi
done
exec "$here/usr/bin/snakekeys" "$@"
EOF
    } >"$appdir/AppRun"
    chmod 755 "$appdir/AppRun"
}

glibc_floor() {
    find "$appdir/usr" -type f \( -name '*.so*' -o -name 'snakekeys*' \) -exec objdump -T {} + 2>/dev/null \
        | grep -o 'GLIBC_[0-9.]*' | sort -Vu | tail -1
}

tool "$appimagetool_url" "$appimagetool_sha" appimagetool
tool "$runtime_url" "$runtime_sha" runtime-x86_64

SnakekeysApp/build.sh </dev/null
program="$(SnakekeysApp/build.sh swift build -c release --show-bin-path </dev/null | tail -1)/snakekeys"
[ -x "$program" ] || fail "no program $program"
swift build --package-path SnakekeysKit -c release --product snakekeysctl </dev/null
ctl="$(swift build --package-path SnakekeysKit -c release --show-bin-path </dev/null)/snakekeysctl"

rm -rf "$appdir"
copy_app "$program" "$ctl"
copy_libraries "$program" "$ctl"
write_desktop_files

image="$out/Snakekeys-$version-x86_64.AppImage"
# (extract and run: appimagetool is itself an AppImage, and a container has no FUSE to mount it)
APPIMAGE_EXTRACT_AND_RUN=1 ARCH=x86_64 timeout 900 "$tools/appimagetool" --no-appstream \
    --runtime-file "$tools/runtime-x86_64" "$appdir" "$image" </dev/null
echo "$image"
echo "needs glibc: $(glibc_floor)"
