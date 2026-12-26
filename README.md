# hfim-template-polarfire-zephyr-hardware

Fault injection on the physical Microchip PolarFire SoC Discovery Kit
(MPFS095T): Zephyr SMP on the four U54 cores, driven by hfim's
`hardware` backend through the board's embedded FlashPro5 and OpenOCD.

The QEMU model of the same SoC and software is
`hfim-template-polarfire-zephyr-qemu`.

## Start

On the Linux machine the board is plugged into, with hfim 1.15.5 or
later installed:

```bash
hfim init polarfire-zephyr-hardware my-campaigns
cd my-campaigns
hfim setup     # the probe package hfim.yaml pins
hfim doctor    # the station: each missing item with the command that fixes it
hfim run campaigns/zephyr_pi_register.yaml --local --workers 1
```

`hfim init` copies this repository into `my-campaigns` as a new git
repository; campaigns, golden runs and results are made there. The
sections below explain each step. The documentation covers the
[hardware backend](https://hi-rest.github.io/hfim/backends/hardware.html)
and the [boards](https://hi-rest.github.io/hfim/boards/README.html).

## How a run works

- **The station** is the Linux machine the board is plugged into by USB
  (connector J4). The one USB cable carries JTAG and three UARTs.
- **The probe** is OpenOCD 0.12.0 as Debian ships it, through the probe
  package `hfim-probe-openocd` that `hfim.yaml` pins, with this board's two
  configs in `probe/`. Each hart gets its own GDB port: E51 3333, U54_1 to U54_4
  3344/3355/3366/3377. Microchip's SoftConsole OpenOCD and its fpServer
  are not needed.
- **Every run starts from a reset.** OpenOCD resets the whole SoC. The HSS
  in eNVM boots again on the E51 and trains the DDR. Then hfim halts the
  four U54s, loads the Zephyr image into low DDR over JTAG and starts them
  at its entry. The E51 keeps running the HSS and is never halted.
- **Injection** is in breakpoint mode. A hardware breakpoint on a symbol
  stops the four U54s together, at a hart's arrival there. One register
  bit of the target U54 is flipped, and the run goes on to `fim_exit`.
  Counters keep running while a hart is halted (dcsr.stopcount = 0), so
  no instruction count is exact on this board.
- **The console** is MMUART4 on FlashPro5 interface 2. Interface 1 is the
  HSS's console.

## Set up a station

Install hfim, then, in this repository:

```bash
hfim setup     # installs the probe package the template pins into ~/.hfim
hfim doctor    # checks the station, below
```

Its `station:` section checks what `board.yaml` lists under
`hardware.host`:
- the packages (OpenOCD, gdb-multiarch, and for the driver dkms and the
  running kernel's headers);
- the `ftdi_sio` fix, built through DKMS from `station/ftdi_sio/`. The
  stock driver leaves the FlashPro5's UARTs unbound;
- the udev rule `station/70-hfim-flashpro5.rules`;
- the `plugdev` and `dialout` groups;
- the board on USB and its console device.

hfim changes nothing on the machine. Each missing need comes with the
exact command that fixes it, `sudo` included, to paste or hand to whoever
administers the machine. Log in again after a group change. A kernel from
backports has its headers there too.

## Build

`hfim run` builds a benchmark when it needs one, with `tools/build.sh`.
The build has two modes:
- **Docker.** With `ZEPHYR_BASE` unset, it builds in the image
  `tools/Dockerfile.build` defines (Zephyr v4.0.0, SDK 0.16.8). That
  needs Docker usable by your user.
- **Native.** With `ZEPHYR_BASE` set, it uses your own toolchain:
  Zephyr v4.0.0, the Zephyr SDK 0.16.8 (`ZEPHYR_SDK_INSTALL_DIR`) and a
  Python with west (`ZEPHYR_PYTHON`). hfim identifies it by the compiler
  binary, Zephyr's commit and west's version (`toolchain:` in hfim.yaml).

Zephyr v4.0.0 has no Discovery Kit. The board files come from
`zephyr/boards/`.

The image is linked at 0x81200000. That is inside the 32 MiB of low DDR
the HSS maps, which the board's default 0x90000000 is not
(`zephyr/discovery_u54.conf`).

The ELF does not depend on where the repository or the toolchain sit:
two checkouts build the same file.

## Run

```bash
hfim run campaigns/zephyr_pi_register.yaml --local --workers 1
```

One board runs one injection at a time.

The first run measures the golden: three runs, the window from
`fim_init` to `fim_exit`, and the arrivals at the breakpoint symbol.

An injection takes about 13 s when masked. It takes about 69 s when it
crashes or hangs, because then the run waits for the campaign's
`timeout`.

## Campaigns

Campaigns include their shared settings:
- `campaigns/shared/discovery.yaml` has the backend, the probe and the
  U54 cluster;
- `campaigns/<benchmark>/<benchmark>.yaml` has the benchmark, its ELF and
  its observables.

A key a campaign states itself wins.

Another Discovery Kit has another FlashPro5 serial. Set its console in
the campaign:

```yaml
hardware:
  console:
    device: /dev/serial/by-id/usb-Microsemi_Embedded_FlashPro5_<SERIAL>-if02-port0
```

## Limits

- No power cycle yet: the reset is OpenOCD's system reset. A board that
  stops answering JTAG needs its USB cable replugged.
- Only the U54s are targets. Injecting into the E51 would disturb the HSS
  and its watchdog service.

## Changelog

0.1.2 sets the minimum to hfim 1.15.5 and removes the unsupported `hardware.inject` key so HFIM can load the board. The register addresses remain in comments.
