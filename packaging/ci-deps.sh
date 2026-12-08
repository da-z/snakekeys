#!/usr/bin/env bash
# What the Swift toolchain's Ubuntu 22.04 image (swift:6.4.3-jammy, .github/workflows) needs to build, test, and
# package the app. Run as root in a throwaway system: it installs packages and changes the font configuration.
#
# Ubuntu 22.04 keeps the AppImage's glibc floor low (2.35), but it is older than the Ooidget libraries need: Wayland
# (wayland-client 1.23, wayland-protocols 1.36) and HarfBuzz (hb_style_get_value, 3.3) are built from their release
# sources into /opt/snakekeys, and the host library is built with the toolchain's clang (GCC 11 and 12 reject
# ooidget-core) over GCC 12's C++ library (clang rejects ooidget-native with GCC 11's). Node.js (the UI bundle's packer) comes from nodejs.org, and Inter, the font the layout tests are
# measured with, from its release. Every download is checked against its SHA-256.
set -euo pipefail

prefix=/opt/snakekeys
wayland=1.23.1
wayland_sha=864fb2a8399e2d0ec39d56e9d9b753c093775beadc6022ce81f441929a81e5ed
protocols=1.38
protocols_sha=ff17292c05159d2b20ce6cacfe42d7e31a28198fa1429a769b03af7c38581dbe
harfbuzz=11.4.5
harfbuzz_sha=0f052eb4ab01d8bae98ba971c954becb32be57d7250f18af343b1d27892e03fa
inter=4.1
inter_sha=9883fdd4a49d4fb66bd8177ba6625ef9a64aa45899767dde3d36aa425756b11e
node=24.23.0
node_sha=2fc22187ff0f84142061112bb34fa8e1f5161172f0735b8aa98ba45917fa2369

export DEBIAN_FRONTEND=noninteractive
apt-get update
# The libraries are those the CMake files of ooidget-native ask pkg-config and find_package for; libffi and expat are
# Wayland's own.
apt-get install -y --no-install-recommends \
    ca-certificates cmake curl file git meson ninja-build patchelf pkg-config unzip xz-utils \
    libcairo2-dev libcurl4-openssl-dev libdbus-1-dev libegl-dev libfontconfig-dev libfreetype-dev libgles-dev \
    libpng-dev libxkbcommon-dev zlib1g-dev \
    libexpat1-dev libffi-dev \
    libstdc++-12-dev fontconfig

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"

fetch() { # url sha256
    local file=${1##*/}
    curl -fsSL --retry 3 --max-time 600 -o "$file" "$1" </dev/null
    echo "$2  $file" | sha256sum -c -
}
gitlab=https://gitlab.freedesktop.org/wayland
fetch "$gitlab/wayland/-/releases/$wayland/downloads/wayland-$wayland.tar.xz" "$wayland_sha"
fetch "$gitlab/wayland-protocols/-/releases/$protocols/downloads/wayland-protocols-$protocols.tar.xz" "$protocols_sha"
fetch "https://github.com/harfbuzz/harfbuzz/releases/download/$harfbuzz/harfbuzz-$harfbuzz.tar.xz" "$harfbuzz_sha"
fetch "https://nodejs.org/dist/v$node/node-v$node-linux-x64.tar.xz" "$node_sha"
for archive in ./*.tar.xz; do tar -xf "$archive"; done

fetch "https://github.com/rsms/inter/releases/download/v$inter/Inter-$inter.zip" "$inter_sha"
unzip -q "Inter-$inter.zip" Inter.ttc
install -Dm644 Inter.ttc /usr/local/share/fonts/Inter.ttc
cat >/etc/fonts/local.conf <<'EOF'
<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "fonts.dtd">
<fontconfig>
  <alias binding="strong"><family>sans-serif</family><prefer><family>Inter</family></prefer></alias>
</fontconfig>
EOF
fc-cache -f

export PKG_CONFIG_PATH="$prefix/lib/pkgconfig:$prefix/share/pkgconfig"
export CC=clang CXX=clang++
meson setup harfbuzz-build "harfbuzz-$harfbuzz" --prefix="$prefix" --libdir=lib --buildtype=release \
    -Dfreetype=enabled -Dglib=disabled -Dgobject=disabled -Dcairo=disabled -Dicu=disabled \
    -Dtests=disabled -Ddocs=disabled -Dutilities=disabled -Dbenchmark=disabled
ninja -C harfbuzz-build install
meson setup wayland-build "wayland-$wayland" --prefix="$prefix" --libdir=lib --buildtype=release \
    -Ddocumentation=false -Dtests=false -Ddtd_validation=false
ninja -C wayland-build install
PATH="$prefix/bin:$PATH" meson setup protocols-build "wayland-protocols-$protocols" --prefix="$prefix" -Dtests=false
ninja -C protocols-build install
mkdir -p "$prefix/node"
cp -a "node-v$node-linux-x64/." "$prefix/node/"

# for the workflow's later steps
if [ -n "${GITHUB_ENV:-}" ]; then
    printf '%s\n' "$prefix/bin" "$prefix/node/bin" >>"$GITHUB_PATH"
    printf '%s\n' "PKG_CONFIG_PATH=$PKG_CONFIG_PATH" "LD_LIBRARY_PATH=$prefix/lib" "CC=$CC" "CXX=$CXX" >>"$GITHUB_ENV"
fi
