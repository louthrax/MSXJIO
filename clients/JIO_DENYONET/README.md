# JIO_DENYONET

Everything for the DenYoNet Ethernet cartridge (Sunrise, W5100 chip, TCP/IP in hardware):

- `DENYDOS2.ROM`, the MSX-DOS 2 ROM of JIO for the DenYoNet: MSX-DOS 2 boots from the JIO server through the
  network, without floppy disk;
- `DENYFLSH.COM`, its flash writer (`denyflsh.asm`);
- its TCP/IP UNAPI BIOS 0.6 by Konamiman, fixed and faster (`denyonet/`, MIT license: `denyonet/LICENSE.txt`; his
  flash loader DENYOROM 1.1 in `denyonet/original/`).

- [DENYDOS2.ROM](#denydos2rom)
- [Build](#build)
- [Flashing the cartridge](#flashing-the-cartridge)
- [Changes to the DenYoNet BIOS](#changes-to-the-denyonet-bios)

## DENYDOS2.ROM

The MSX-DOS 2 ROM of JIO (`clients/JIO_MSX-DOS`, target `dos2deny`), without the DenYoNet BIOS nor UNAPI: the disk
ROM itself, whose drives are on the JIO server. It resets the W5100, gets its IP address by DHCP (ESC cancels: no JIO
drive) and drives the W5100 directly, the transfer routines below HIMEM. Blocks: 0 the disk ROM, 1 the kernel (copied
to RAM), 2 the W5100 initialization and DHCP. Works in any slot, expanded or not. A copy on the JIO drive runs at
about 61 KB/s (read and write at once, VG-8235). The MAC address and the server are at a fixed place, 7FECH of
block 0: `"JIOC"`, MAC (6 bytes), server IP (4), TCP port (2, big endian), 4 free bytes.

ESC held at boot: the ROM installs nothing, the MSX boots without it (from its own disk drive).

The JIO server (192.168.1.10:1985 by default) is set when flashing (`/server:` option of `DENYFLSH`), or when
building (`0_Build.sh --server <a.b.c.d>[:<port>]`).

Real W5100, not emulated by openMSX: socket buffers of 2 KB (RMSR = TMSR = 55H, as the original BIOS: 8 KB for the
socket 0 made it drop full size frames, 4 KB did not work either); `Sn_TX_WR` read back before the `SEND` is not the
value written (kept in RAM); state `SOCK_ARP` (11H) while connecting.

## Build

```
./0_Build.sh [--server <a.b.c.d>[:<port>]]
```

Needs `sjasmplus` (https://github.com/z00m128/sjasmplus: DenYoNet BIOS) and `z88dk-z80asm`
(JIO, `DENYFLSH`) in the PATH. It checks first that the DenYoNet sources without the changes give back the files of Konamiman
(`denyonet/original/`) byte for byte. Makes in `0_Builds`:

| File | |
|---|---|
| `DENYDOS2.ROM` | MSX-DOS 2 ROM of JIO for the DenYoNet |
| `DENYTCP.ROM` | DenYoNet BIOS (TCP/IP UNAPI), fixed |
| `DENYFLSH.COM` | flash writer |
| `DENYINIT.COM` | initializes a DenYoNet BIOS left uninitialized (ESC held at boot) |
| `openMSX/DENYDOS2_flash.rom` | `DENYDOS2.ROM` as the whole flash (DenYoNet device of myOpenMSX) |

## Flashing the cartridge

```
DENYFLSH <file> <slot>[-<subslot>] [/mac:XX-XX-XX-XX-XX-XX] [/server:<a.b.c.d>[:<port>]]
```

MSX-DOS 1 or 2. The MAC address and the JIO server are kept from the flash when not given (MAC at the fixed place of
a JIO ROM, else at 4010H: DenYoNet BIOS). The file is read first (by parts of 1 KB, those of FFH only not kept: 35 KB
of RAM for `DENYDOS2.ROM`), then the flash ID is checked, the flash erased and written with the interrupts disabled
and the interrupt hooks off, without MSX-DOS call, and read again to check it. Always give the slot.

- From the MSX-DOS 2 booted by `DENYDOS2.ROM` (network): that MSX-DOS is gone once the flash is erased, the MSX
  restarts on the new ROM at the end. If the flash fails, the MSX stops: flash again after a boot with ESC.
- From another disk, ESC held from power on (the ROM of the cartridge installs nothing): back to MSX-DOS, then reset
  the MSX.

`DENYFLSH DENYTCP.ROM <slot>` puts back the DenYoNet BIOS (`denyonet/original/denyotcp.rom`: Konamiman's).

## Changes to the DenYoNet BIOS

`denyonet/denyotcp.asm` is `denyonet/original/denyotcp.asm` adapted to sjasmplus (binary literals without spaces, macro
parameter without `@`, no `.label`), with the changes below under build options. `0_Build.sh` checks first that the
source without the changes (`-DORIGINAL=1`) gives back `denyonet/original/denyotcp.rom` and `denytcp2.rom`
(`-DNO_INIT_BOOT=1`) byte for byte.

**LAZY_INIT.** The original BIOS sets up everything at boot: W5100 reset, data area, timer interrupt hook. The DHCP
then runs from the timer interrupt, and MSX-DOS hangs when it starts during it (at its first message): one had to
wait before booting MSX-DOS. Now only the EXTBIO hook is set at boot, so that the UNAPI implementation is visible.
The rest is set up by the first search of the TCP/IP implementation through EXTBIO (a program that uses the network,
`JIO-ROM.COM`...), which then waits for the DHCP, 10 seconds at most. Holding ESC at boot still leaves the cartridge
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
