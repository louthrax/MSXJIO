# JIO_DENYONET

Everything for the DenYoNet Ethernet cartridge (Sunrise, W5100 chip, TCP/IP in hardware):

- flash images that boot MSX-DOS 2 from the JIO server through the network, without floppy disk;
- its TCP/IP UNAPI BIOS and flash loader, version 0.6 and 1.1 by Konamiman, fixed and faster (`denyonet/`, MIT
  license: `denyonet/LICENSE.txt`).

- [Network boot images](#network-boot-images)
- [Build](#build)
- [Flashing the cartridge](#flashing-the-cartridge)
- [Changes to the DenYoNet BIOS and flash loader](#changes-to-the-denyonet-bios-and-flash-loader)

## Network boot images

The 48 KB images hold the DenYoNet BIOS, then the JIO MSX-DOS 2 ROM run in RAM and its kernel (as `JIO-ROM.COM`,
`clients/JIO_ROM`). At boot, once all the ROMs are initialized, the loader (`jiodeny.asm`, `loader.asm`) starts
MSX-DOS 2 with drive A: on the JIO server, through the network. Hold J at boot for the normal boot. Needs a memory
mapper of 128 KB.

- `DENYJIO.ROM`: the network link through the TCP/IP UNAPI of the BIOS.
- `DENYJIOD.ROM`: the TCP state, send and receive functions done directly on the W5100 by JIO
  (`clients/JIO_ROM/netdirect.asm`), the UNAPI only for the rest (connection, DHCP...). About 25 % faster (copy on an
  HB-F1XDJ: read 63 -> 77 KB/s, write 48 -> 64 KB/s), TPA 512 bytes smaller. Only with the DenYoNet in a primary slot
  that is not expanded: else it works through the UNAPI, as `DENYJIO.ROM`. The boot shows "direct" after the slot
  when it is on.

The JIO server (192.168.1.10:1985 by default) is set when flashing (`/server:` option of `DENYOROM`), or when
building (`0_Build.sh --server <a.b.c.d>[:<port>]`).

## Build

```
./0_Build.sh [--server <a.b.c.d>[:<port>]]
```

Needs `sjasmplus` (https://github.com/z00m128/sjasmplus: DenYoNet BIOS, `DENYOROM`) and `z88dk-z80asm`
(JIO) in the PATH. It checks first that the DenYoNet sources without the changes give back the files of Konamiman
(`denyonet/original/`) byte for byte. Makes in `0_Builds`:

| File | |
|---|---|
| `DENYJIO.ROM`, `FLASHJIO.BAT` | network boot image through the UNAPI, and `FLASHJIO <server>[:<port>] <slot>` to flash it |
| `DENYJIOD.ROM`, `FLASHJID.BAT` | network boot image with the direct access to the W5100, and `FLASHJID <server>[:<port>] <slot>` |
| `DENYTCP.ROM`, `FLASHDNY.BAT` | DenYoNet BIOS alone (no network boot), and `FLASHDNY <slot>` |
| `DENYOROM.COM` | flash loader |
| `DENYINIT.COM` | initializes a DenYoNet left uninitialized (ESC held at boot) |

## Flashing the cartridge

1. Boot the MSX holding ESC until the DenYoNet message says it is not initialized. An initialized DenYoNet has its
   timer interrupt hook in the flash ROM that is being erased: the MSX would crash during the flashing.
2. `FLASHJIO <server>[:<port>] <slot>`, `FLASHJID ...` or `FLASHDNY <slot>`. The MAC address in the cartridge is
   kept. Always give the slot: without it, the slot 1 is written, whatever cartridge is there.
3. Switch the MSX off and on.

If the new ROM does not work, the same steps with `denyonet/original/denyotcp.rom` put back the original BIOS: ESC at
boot is checked before anything is changed.

## Changes to the DenYoNet BIOS and flash loader

`denyonet/denyotcp.asm` is `denyonet/original/denyotcp.asm` adapted to sjasmplus (binary literals without spaces, macro
parameter without `@`, no `.label`), with the changes below under build options. `0_Build.sh` checks first that the
source without the changes (`-DORIGINAL=1`) gives back `denyonet/original/denyotcp.rom` and `denytcp2.rom`
(`-DNO_INIT_BOOT=1`) byte for byte.

**LAZY_INIT.** The original BIOS sets up everything at boot: W5100 reset, data area, timer interrupt hook. The DHCP
then runs from the timer interrupt, and MSX-DOS hangs when it starts during it (at its first message): one had to
wait before booting MSX-DOS. Now only the EXTBIO hook is set at boot, so that the UNAPI implementation is visible.
The rest is set up by the first search of the TCP/IP implementation through EXTBIO (a program that uses the network,
JIO-ROM.COM...), which then waits for the DHCP, 10 seconds at most. Holding ESC at boot still leaves the cartridge
uninitialized, and `DENYINIT.COM` or `CALL DENYOINIT` then set up everything as before.

**FIX_WAIT.** `TCPIP_WAIT` wrote its `PREV_TIMER` variable (9017h in the W5100 RAM) without switching the W5100 in
page 2: the 2 bytes at 9017h of the caller's page 2 got the system timer. A write of MSX-DOS through JIO-ROM.COM had 2
corrupted bytes per 16 KB written. `TCPIP_WAIT` now waits for the next tick of the system timer, without variable.

**FAST_SLOT, FAST_COPY** (speed). Page 2 is switched between the W5100 and the caller's RAM (at each function, and
every 512 bytes of data in page 2) by writing the port A8h instead of calling `ENASLT`, when the DenYoNet is in a
primary slot that is not expanded (else `ENASLT`, as before): no subslot register is changed, so going back to the
caller's RAM only needs its primary slot. The data are copied by unrolled `LDI` instead of `LDIR`. Measured on an
HB-F1XDJ: sending 87 -> 100 KB/s (page 3) and 46.5 -> 54.5 KB/s (page 2), receiving 103 -> 123 KB/s
(page 3, with a byte sent back after each block, as JIO does: the W5100 does not tell the server that its buffer
was read, any packet sent carries the new window). The cost of a call barely changes (5390 -> 5100 Z80
cycles): it is mostly the inter-slot call.

**DENYOROM.COM** (`denyonet/denyorom.asm`, flash loader 1.1 of Konamiman, fixed):
- The blocks of 16 KB after the first one were all written to the flash segment 0: the port 28h was never set when
  writing. A file over 16 KB failed with "Failed to write on the flash memory", the other segments left erased. Each
  block is now written to its segment, and the segment 0 (BIOS) is visible again at the end.
- `/mac:keep` printed the MAC read at 4010h of the ROM, then checked its first byte at 4010h again, after MSX-DOS had
  put the TPA back in page 1: "Invalid MAC address in ROM" depending on what the TPA held there. The byte read with
  the MAC is checked now.
- New option `/server:<a.b.c.d>[:<port>]` (port 1985 by default): JIO server of the JIO network boot image
  (`DENYJIO.ROM`, `DENYJIOD.ROM`), written in the 6 bytes after the `JIOSRV` mark of its first
  block before the flash is erased. Empty (`/server:`): the server of the image is kept. No mark in the file: error,
  nothing written.
