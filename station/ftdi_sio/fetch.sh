#!/bin/bash
# SPDX-FileCopyrightText: 2026 HI-REST and the HFIM contributors
# SPDX-License-Identifier: MIT
# DKMS PRE_BUILD: the ftdi_sio source of the kernel being built for (its
# major.minor release in Linus's tree), with fix.patch applied. DKMS sets
# $kernelver; outside DKMS the running kernel is used.
set -euo pipefail
ver="${kernelver:-$(uname -r)}"
tag="v$(echo "$ver" | awk -F. '{print $1"."$2}')"
base="https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/drivers/usb/serial"
for f in ftdi_sio.h ftdi_sio_ids.h ftdi_sio.c; do
    curl -fsSL "$base/$f?h=$tag" -o "$f"
done
patch ftdi_sio.c fix.patch
