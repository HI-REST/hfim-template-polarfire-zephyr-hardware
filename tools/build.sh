#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 HI-REST and the HFIM contributors
# SPDX-License-Identifier: MIT
# Build a Zephyr SMP benchmark for the 4 U54s of the Discovery Kit: one
# ELF, loaded over JTAG into low DDR by the hardware backend. Output goes
# to build/<benchmark>/zephyr.elf, the path the campaigns name.
#
# With ZEPHYR_BASE unset it builds the toolchain into a Docker image
# (tools/Dockerfile.build, once, tagged by the Dockerfile's hash) and runs
# itself there, so a machine with Docker needs nothing else. hfim run and
# hfim build call it that way, through `build:` in ../hfim.yaml.
#
# Usage:
#   ./build.sh [SAMPLE_DIR] [WORKDIR]
# or, with a toolchain of your own instead of the image:
#   ZEPHYR_BASE=<zephyr v4.0.0 checkout> \
#   ZEPHYR_SDK_INSTALL_DIR=<zephyr-sdk-0.16.8> \
#   ZEPHYR_PYTHON=<python3 with west+pyelftools+pyyaml installed> \
#     ./build.sh [SAMPLE_DIR] [WORKDIR]
#
# With no arguments it builds every benchmark under ../benchmarks (all but
# common/) into build/<name>/.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"

if [ -z "${ZEPHYR_BASE:-}" ]; then
    command -v docker >/dev/null || {
        echo "FAIL: no ZEPHYR_BASE and no docker. Install Docker, or set ZEPHYR_BASE," \
             "ZEPHYR_SDK_INSTALL_DIR and ZEPHYR_PYTHON to a toolchain of your own."; exit 1; }
    TAG="$( (sha256sum "$HERE/Dockerfile.build" 2>/dev/null || shasum -a 256 "$HERE/Dockerfile.build") | cut -c1-12)"
    IMAGE="hfim-polarfire-zephyr-hardware-build:$TAG"
    # linux/amd64 on every host: the image is identified by this Dockerfile
    # alone, so its compilers must be the same binaries wherever it is built.
    PLATFORM=linux/amd64
    if [ "$(docker image inspect -f '{{.Os}}/{{.Architecture}}' "$IMAGE" 2>/dev/null)" != "$PLATFORM" ]; then
        echo "=== building the toolchain image $IMAGE for $PLATFORM (once; several minutes) ==="
        docker build --platform "$PLATFORM" -t "$IMAGE" -f "$HERE/Dockerfile.build" "$HERE"
    fi
    ARGS=()
    for a in "$@"; do ARGS+=("$(cd "$(dirname "$a")" 2>/dev/null && pwd)/$(basename "$a")"); done
    exec docker run --rm --platform "$PLATFORM" -u "$(id -u):$(id -g)" -e HOME=/tmp \
        -v "$ROOT:$ROOT" -w "$ROOT" "$IMAGE" "$HERE/build.sh" ${ARGS[@]+"${ARGS[@]}"}
fi

if [ $# -eq 0 ]; then
    for bench in "$ROOT"/benchmarks/*/; do
        name="$(basename "$bench")"
        [ "$name" = common ] && continue
        "$0" "$ROOT/benchmarks/$name" "$ROOT/build/$name"
    done
    exit 0
fi

: "${ZEPHYR_SDK_INSTALL_DIR:?set ZEPHYR_SDK_INSTALL_DIR to a Zephyr SDK 0.16.8}"
ZEPHYR_PYTHON="${ZEPHYR_PYTHON:?set ZEPHYR_PYTHON to a python3 with west+pyelftools+pyyaml}"
export ZEPHYR_TOOLCHAIN_VARIANT=zephyr

SAMPLE_DIR="$(cd "$1" && pwd)"
WORKDIR="${2:-$ROOT/build/$(basename "$SAMPLE_DIR")}"
mkdir -p "$WORKDIR"

# The ELF must not depend on where this repository, Zephyr or the SDK sit:
# hfim keys a Golden by its content. Every path that reaches the DWARF or
# an assert string maps to a fixed name.
PREFIX_MAP="-ffile-prefix-map=$ROOT=. -Wa,--debug-prefix-map=$ROOT=."
_map_out() {  # _map_out <dir> <name>
    [ -n "$1" ] && [ -d "$1" ] || return 0
    local d; d="$(cd "$1" && pwd)"
    PREFIX_MAP="$PREFIX_MAP -ffile-prefix-map=$d=$2 -Wa,--debug-prefix-map=$d=$2"
}
_map_out "$ZEPHYR_BASE" zephyr
_map_out "$ZEPHYR_SDK_INSTALL_DIR" zephyr-sdk
export SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git -C "$ROOT" log -1 --format=%ct 2>/dev/null || echo 0)}"
export LC_ALL=C TZ=UTC

# The board files are this template's (zephyr/boards), not Zephyr's: v4.0.0
# has no Discovery Kit. The image goes to 0x81200000, inside the 32 MiB of
# low DDR the HSS maps (zephyr/discovery_u54.conf).
ZEPHYR_BUILD="$WORKDIR/zephyr_build"
# Configured from scratch every time: a CMake cache from the other mode
# names compilers and a ZEPHYR_BASE that do not exist here. hfim runs this
# only when an input changed, so nothing is gained by reusing it.
rm -rf "$ZEPHYR_BUILD"
cmake -B "$ZEPHYR_BUILD" -S "$SAMPLE_DIR" -GNinja \
    -DBOARD=mpfs_discovery/polarfire/u54 \
    -DBOARD_ROOT="$ROOT/zephyr" \
    -DPython3_EXECUTABLE="$ZEPHYR_PYTHON" \
    "-DEXTRA_CONF_FILE=$ROOT/zephyr/smp_4cpu.conf;$ROOT/zephyr/discovery_u54.conf" \
    -DEXTRA_CFLAGS="$PREFIX_MAP" -DEXTRA_AFLAGS="$PREFIX_MAP" \
    -DZEPHYR_MODULES="${ZEPHYR_MODULES:-}"
ninja -C "$ZEPHYR_BUILD"
ENTRY="$(LC_ALL=C readelf -h "$ZEPHYR_BUILD/zephyr/zephyr.elf" | awk '/Entry point/{print $NF}')"
[ "$ENTRY" = "0x81200000" ] || { echo "FAIL: Zephyr entry point $ENTRY, expected 0x81200000"; exit 1; }
cp "$ZEPHYR_BUILD/zephyr/zephyr.elf" "$WORKDIR/zephyr.elf"
# Built in the image, Zephyr's links into ZEPHYR_BASE dangle on the host.
find "$ZEPHYR_BUILD" -type l -lname "$ZEPHYR_BASE/*" -delete
echo "built: $WORKDIR/zephyr.elf (entry $ENTRY)"
