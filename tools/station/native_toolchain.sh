#!/usr/bin/env bash
# Install the toolchain tools/build.sh needs to build natively, for a
# station that does not use Docker: Zephyr v4.0.0 (no west modules), the
# Zephyr SDK 0.16.8 with only its riscv64 toolchain, and a Python with west.
# The same pins as tools/Dockerfile.build, checked by sha256.
#
#   tools/station/native_toolchain.sh [DIR]      default: ~/hfim-tools
#
# Then build with the three variables it prints. Running it again changes
# nothing that is already in place. linux-x86_64 only.
set -euo pipefail
DIR="${1:-$HOME/hfim-tools}"
ZEPHYR_COMMIT=8469084dfae85f854555f0607f2c838dad097235   # v4.0.0
SDK=0.16.8
SDK_URL="https://github.com/zephyrproject-rtos/sdk-ng/releases/download/v$SDK"
SDK_MIN="zephyr-sdk-${SDK}_linux-x86_64_minimal.tar.xz"
SDK_MIN_SHA=c323afcd22149ef0f217759a478bf8b3a42d2e36c89b653a0b875db88d7677e4
SDK_RV="toolchain_linux-x86_64_riscv64-zephyr-elf.tar.xz"
SDK_RV_SHA=de284cb58a7c4afb6a240aebf9a22eadad50999a12a83b5de29cba9822802690

[ "$(uname -m)" = x86_64 ] || { echo "FAIL: linux-x86_64 only (use the Docker build elsewhere)"; exit 1; }
mkdir -p "$DIR/dl"

fetch() {  # fetch <file> <sha256>
    local f="$DIR/dl/$1"
    if [ ! -f "$f" ] || ! echo "$2  $f" | sha256sum -c --status; then
        curl -fL "$SDK_URL/$1" -o "$f.part"
        echo "$2  $f.part" | sha256sum -c --status || { echo "FAIL: $1 checksum"; rm -f "$f.part"; exit 1; }
        mv "$f.part" "$f"
    fi
}

SDK_DIR="$DIR/zephyr-sdk-$SDK"
if [ ! -x "$SDK_DIR/riscv64-zephyr-elf/bin/riscv64-zephyr-elf-gcc" ]; then
    fetch "$SDK_MIN" "$SDK_MIN_SHA"
    fetch "$SDK_RV" "$SDK_RV_SHA"
    tar -xJf "$DIR/dl/$SDK_MIN" -C "$DIR"
    tar -xJf "$DIR/dl/$SDK_RV" -C "$SDK_DIR"
fi

ZEPHYR="$DIR/zephyr-v4.0.0"
if [ "$(git -C "$ZEPHYR" rev-parse HEAD 2>/dev/null)" != "$ZEPHYR_COMMIT" ]; then
    rm -rf "$ZEPHYR"
    git init -q "$ZEPHYR"
    git -C "$ZEPHYR" fetch -q --depth 1 https://github.com/zephyrproject-rtos/zephyr "$ZEPHYR_COMMIT"
    git -C "$ZEPHYR" checkout -q FETCH_HEAD
fi

VENV="$DIR/zephyr-venv"
if ! "$VENV/bin/python3" -m west --version >/dev/null 2>&1; then
    python3 -m venv "$VENV"
    "$VENV/bin/pip" install -q -r "$ZEPHYR/scripts/requirements-base.txt"
fi

# The variables tools/build.sh reads, in one file a shell sources.
printf 'export ZEPHYR_BASE=%s\nexport ZEPHYR_SDK_INSTALL_DIR=%s\nexport ZEPHYR_PYTHON=%s\n' \
    "$ZEPHYR" "$SDK_DIR" "$VENV/bin/python3" > "$DIR/env.sh"
echo "ok: native toolchain in $DIR. Before building: . $DIR/env.sh"
echo "    (or add that line to ~/.bashrc)"
