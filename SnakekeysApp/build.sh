#!/usr/bin/env bash
# Snakekeys: ./build.sh [test | snapshot <folder> | run | install]   (the options of ooidget-swift's build.sh)
#
# Needs ooidget-swift, ooidget-native and ooidget-core: the submodules in libs/ by default, or the checkouts in the
# folder OOIDGET_DIR names. OOIDGET_NATIVE_DIR and OOIDGET_CORE_DIR override the two the host is built from.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
ooidget="$(cd "${OOIDGET_DIR:-$here/../libs}" && pwd)"
export OOIDGET_DIR="$ooidget"
export OOIDGET_NATIVE_DIR="${OOIDGET_NATIVE_DIR:-$ooidget/ooidget-native}"
export OOIDGET_CORE_DIR="${OOIDGET_CORE_DIR:-$ooidget/ooidget-core}"
for d in "$ooidget/ooidget-swift" "$OOIDGET_NATIVE_DIR" "$OOIDGET_CORE_DIR"; do
    [ -d "$d" ] || { echo "build.sh: no checkout at $d (run: git submodule update --init)" >&2; exit 1; }
done
cd "$here" && exec "$ooidget/ooidget-swift/build.sh" --name Snakekeys --id snakekeys --comment "Settings for Razer keyboards" "$@"
