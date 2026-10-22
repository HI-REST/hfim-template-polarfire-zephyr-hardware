#!/usr/bin/env bash
# What a Linux machine needs to be this template's station, the host the
# Discovery Kit is plugged into by USB. By default it only checks and
# changes nothing; --apply installs what is missing (it asks for sudo).
#
#   tools/station/setup.sh            check, one line per need
#   tools/station/setup.sh --apply    install what is missing, then check
#
# Debian 12/13 or Ubuntu, x86-64 or arm64. Exit status 0 when every need
# is met; the board itself is reported but does not fail the check, so a
# station can be prepared before the board arrives.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
APPLY=0
[ "${1:-}" = "--apply" ] && APPLY=1

PACKAGES=(openocd gdb-multiarch dkms curl git patch cmake ninja-build device-tree-compiler python3-venv)
RULE=/etc/udev/rules.d/70-hfim-flashpro5.rules
KVER="$(uname -r)"
missing=0

ok()   { echo "ok    $1"; }
miss() { echo "MISS  $1"; echo "      fix: $2"; missing=$((missing + 1)); }
note() { echo "note  $1"; }

headers_pkg() { echo "linux-headers-$KVER"; }

if [ $APPLY = 1 ]; then
    sudo apt-get update -q
    # Headers for the running kernel. A kernel from backports (Debian 13 on
    # recent hardware) has its headers there too.
    if ! sudo apt-get install -y "${PACKAGES[@]}" "$(headers_pkg)"; then
        codename="$(. /etc/os-release && echo "${VERSION_CODENAME:-}")"
        sudo apt-get install -y -t "$codename-backports" "$(headers_pkg)" || true
        sudo apt-get install -y "${PACKAGES[@]}"
    fi
    if ! /usr/sbin/dkms status -m ftdi_sio -v 1 -k "$KVER" 2>/dev/null | grep -q installed; then
        sudo rm -rf /usr/src/ftdi_sio-1
        sudo cp -r "$HERE/ftdi_sio" /usr/src/ftdi_sio-1
        /usr/sbin/dkms status -m ftdi_sio -v 1 2>/dev/null | grep -q ftdi_sio || sudo dkms add -m ftdi_sio -v 1
        sudo dkms build -m ftdi_sio -v 1 -k "$KVER" && sudo dkms install -m ftdi_sio -v 1 -k "$KVER"
        sudo modprobe -r ftdi_sio 2>/dev/null; sudo modprobe ftdi_sio
    fi
    sudo install -m 0644 "$HERE/70-hfim-flashpro5.rules" "$RULE"
    sudo udevadm control --reload-rules && sudo udevadm trigger
    for g in plugdev dialout; do
        id -nG "$USER" | tr ' ' '\n' | grep -qx "$g" || sudo usermod -aG "$g" "$USER"
    done
    echo "---"
fi

# --- host packages ----------------------------------------------------------
for p in "${PACKAGES[@]}" "$(headers_pkg)"; do
    if dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "install ok installed"; then
        ok "package $p"
    else
        miss "package $p" "tools/station/setup.sh --apply (or: sudo apt-get install $p)"
    fi
done
if command -v openocd >/dev/null; then
    v="$(openocd --version 2>&1 | head -1)"
    case "$v" in *0.12.*|*0.13.*) ok "openocd: $v" ;;
        *) miss "openocd 0.12 or newer (found: $v)" "the probe needs upstream MPFS support (target/microchip/mpfs.cfg)" ;; esac
fi

# --- the UART driver ----------------------------------------------------------
if /usr/sbin/dkms status -m ftdi_sio -v 1 -k "$KVER" 2>/dev/null | grep -q installed; then
    ok "ftdi_sio with the FlashPro5 fix, built for $KVER"
else
    miss "ftdi_sio with the FlashPro5 fix for $KVER (stock ftdi_sio leaves the FlashPro5 UARTs unbound)" \
         "tools/station/setup.sh --apply"
fi
if command -v mokutil >/dev/null && mokutil --sb-state 2>/dev/null | grep -q "SecureBoot enabled"; then
    note "Secure Boot is on: the DKMS module loads only if its key (/var/lib/dkms/mok.pub) is enrolled (sudo mokutil --import /var/lib/dkms/mok.pub, then reboot)"
fi

# --- device access ------------------------------------------------------------
if [ -f "$RULE" ] && cmp -s "$RULE" "$HERE/70-hfim-flashpro5.rules"; then
    ok "udev rule $RULE"
else
    miss "udev rule $RULE" "tools/station/setup.sh --apply"
fi
for g in plugdev dialout; do
    if id -nG "$USER" | tr ' ' '\n' | grep -qx "$g"; then
        ok "user $USER in group $g"
    else
        miss "user $USER in group $g" "sudo usermod -aG $g $USER, then log in again"
    fi
done

# --- hfim and the build -------------------------------------------------------
if command -v hfim >/dev/null; then
    ok "hfim: $(hfim --version 2>&1 | tail -1)"
else
    miss "hfim on PATH" "install hfim-core 1.14 or newer (see the hfim install guide), or put its venv's bin on PATH"
fi
if docker info >/dev/null 2>&1; then
    ok "docker (tools/build.sh builds in its image)"
elif [ -n "${ZEPHYR_BASE:-}" ] && [ -n "${ZEPHYR_SDK_INSTALL_DIR:-}" ] && [ -n "${ZEPHYR_PYTHON:-}" ]; then
    ok "native toolchain: ZEPHYR_BASE=$ZEPHYR_BASE"
else
    miss "a way to build: docker usable by $USER, or ZEPHYR_BASE, ZEPHYR_SDK_INSTALL_DIR and ZEPHYR_PYTHON set" \
         "sudo usermod -aG docker $USER, or tools/station/native_toolchain.sh, then . ~/hfim-tools/env.sh"
fi

# --- the board (reported, not required) ---------------------------------------
if [ -e /sys/bus/usb/devices ] && grep -qsx 1514 /sys/bus/usb/devices/*/idVendor \
        && grep -qsx 2008 /sys/bus/usb/devices/*/idProduct; then
    ok "board: embedded FlashPro5 (1514:2008) on USB"
    for i in 01 02; do
        dev="$(ls /dev/serial/by-id/*Embedded_FlashPro5*-if$i-port0 2>/dev/null | head -1)"
        if [ -n "$dev" ]; then ok "console if$i: $dev"
        else note "console if$i: not present (driver not bound yet? replug the board after --apply)"; fi
    done
    note "board.yaml names the console of serial 03ARCHUL; another board sets hardware.console.device in its campaign"
else
    note "board: no FlashPro5 on USB (plug the Discovery Kit's USB-C J4 in)"
fi

echo "---"
if [ $missing = 0 ]; then echo "station ready"; else echo "$missing need(s) missing"; fi
[ $missing = 0 ]
