#!/usr/bin/env bash
set -euo pipefail

# JIO ROMs: MSX-DOS 1 (dos1) and MSX-DOS 2 (dos2, JIO drives and local drives, e.g. the internal floppy drive).
# The serial lines are tried in turn at boot until the server answers (JioPorts of drv_jio.asm):
#   dos1, dos2           JIO cartridge (herraa1/msx-jio-cart-v1, I/O ports 00H, 20H, 30H probed), joystick port 2,
#                        joystick port 1
#   dos1safe, dos2safe   joystick ports 2 and 1 only (JIOSAFE): no I/O port written to probe the cartridge (other
#                        devices could be at these ports)
# Usage: 0_Build.sh [dos1] [dos2] [dos1safe] [dos2safe] [dos2ram] [dos2deny] [--no-iar]  (all the ROMs but dos2ram
#        and dos2deny by default)
#   --no-iar   drv_jio_c.asm and drv_jio_deny_c.asm used as is (no IAR compiler step, which needs wibo and iccz80.exe
#              of the MSX projects, see MSXBIN below)
#   dos2ram    MSX-DOS 2 ROM run in RAM (RAMROM, see p3_paging.asm), for JIO-ROM.COM (clients/JIO_ROM) and
#              JIO-ROM.CAS (clients/JIO_CAS): 0_Temp/jio_dos2_ram.rom (not a ROM to flash), map file in 0_Temp/dos2_ram
#   dos2deny   MSX-DOS 2 ROM of the DenYoNet (DENYONET, work in progress, clients/JIO_DENYONET): the TCP connection of
#              its W5100 instead of a serial line, no CRC. 48 KB: flash segments 0 to 2 (page 1 of each)
# ROMs in 0_Builds, intermediate and generated files (IAR compiler) in 0_Temp.

cd "$(dirname "$0")"

ROMS=()
IAR=1
for ARG in "$@"; do
    case "$ARG" in
        dos1|dos2|dos1safe|dos2safe|dos2ram|dos2deny) ROMS+=("$ARG") ;;
        --no-iar)  IAR=0 ;;
        *)         echo "Usage: $0 [dos1] [dos2] [dos1safe] [dos2safe] [dos2ram] [dos2deny] [--no-iar]" >&2; exit 2 ;;
    esac
done
[ ${#ROMS[@]} -gt 0 ] || ROMS=(dos1 dos2 dos1safe dos2safe)

mkdir -p 0_Builds 0_Temp

# C part of the driver (drv_jio.c), compiled by IAR to drv_jio_c.asm (serial link) and drv_jio_deny_c.asm (DENYONET:
# no CRC). IAR run by wibo, as in the MSX projects (MSXBIN: their bin folder, default ../../../MSX/bin).
if [ "$IAR" = 1 ]; then
    MSXBIN=${MSXBIN:-../../../MSX/bin}
    ICC=("$MSXBIN/linux/wibo" "$MSXBIN/iccz80.exe")
    if [ ! -x "${ICC[0]}" ] || [ ! -f "${ICC[1]}" ]; then
        echo "IAR compiler not found (${ICC[*]}): set MSXBIN, or use --no-iar" >&2
        exit 1
    fi
    for V in drv_jio_c: drv_jio_deny_c:-DDENYONET; do
        "${ICC[@]}" drv_jio.c -z9 -uu ${V#*:} -a "0_Temp/${V%%:*}.as" > "0_Temp/${V%%:*}.log"
        mv -f drv_jio.r01 0_Temp/ 2> /dev/null || true
        ./clean_iar_asm.py "0_Temp/${V%%:*}.as" "${V%%:*}.asm" > /dev/null
    done
fi

# build date of the ROMs (INCLUDE "rdate.inc" in drv_jio.asm, found with -I0_Temp)
date +"db \"%Y-%m-%d\"" > 0_Temp/rdate.inc

# the driver must end before its CRC table (ORG 7E00H), or 8000H without it: the linker does not check it
check_driver() { # assembled ROM (without extension)
    local TAIL HEAD
    TAIL=$(awk '/^__DRV_JIO_tail / { print strtonum("0x" substr($3,2)) }' "$1.map")
    HEAD=$(awk '/^__DRV_CRCTAB_head / { print strtonum("0x" substr($3,2)) }' "$1.map")
    HEAD=${HEAD:-32768}			# DENYONET: no CRC table, the driver ends the page
    if [ "$TAIL" -gt "$HEAD" ]; then
        echo "$(basename "$1"): driver too big ($((TAIL - HEAD)) bytes over its CRC table)" >&2
        exit 1
    fi
}

# ROM (assembled, 16 or 32 KB) and its 64 KB versions: page 1 (4000H) of a 64 KB ROM, and for the NMS 8220
# (16 KB ROM: at 0; 32 KB ROM: its first half at 4000H and C000H, its second half at 0 and 8000H)
build_rom() { # name size sources...
    local NAME=$1 SIZE=$2
    shift 2
    local OBJ=0_Temp/$NAME
    local ROM=0_Builds/jio_$NAME

    rm -rf "$OBJ"
    mkdir -p "$OBJ"
    z88dk-z80asm -b -d -l -m -I0_Temp -O"$OBJ" -o=jio_$NAME.bin "$@"
    check_driver "$OBJ/jio_$NAME"
    z88dk-appmake +glue -b "$OBJ/jio_$NAME" --filler 0xFF --clean
    z88dk-appmake +rom -b "$OBJ/jio_${NAME}__.bin" -o "$ROM.rom" -s "$SIZE" --org 0
    z88dk-appmake +rom -b "$OBJ/jio_${NAME}__.bin" -o "${ROM}_64k.rom" -s 65536 --org 16384 --fill 0xFF

    dd if=/dev/zero bs=1 count=65536 status=none | tr '\0' '\377' > "${ROM}_64k_NMS_8220.rom"
    if [ "$SIZE" = 16384 ]; then
        dd if="$ROM.rom" of="${ROM}_64k_NMS_8220.rom" bs=1 count=16384 skip=0     seek=0     conv=notrunc status=none
    else
        dd if="$ROM.rom" of="${ROM}_64k_NMS_8220.rom" bs=1 count=16384 skip=0     seek=16384 conv=notrunc status=none
        dd if="$ROM.rom" of="${ROM}_64k_NMS_8220.rom" bs=1 count=16384 skip=0     seek=49152 conv=notrunc status=none
        dd if="$ROM.rom" of="${ROM}_64k_NMS_8220.rom" bs=1 count=16384 skip=16384 seek=0     conv=notrunc status=none
        dd if="$ROM.rom" of="${ROM}_64k_NMS_8220.rom" bs=1 count=16384 skip=16384 seek=32768 conv=notrunc status=none
    fi
    echo "$ROM.rom, ${ROM}_64k.rom, ${ROM}_64k_NMS_8220.rom"
}

# ROM run in RAM (32 KB: page 1, kernel), only in 0_Temp
build_ram_rom() { # name sources...
    local NAME=$1
    shift
    local OBJ=0_Temp/$NAME
    rm -rf "$OBJ"
    mkdir -p "$OBJ"
    z88dk-z80asm -b -d -l -m -I0_Temp -O"$OBJ" -o=jio_$NAME.bin "$@"
    check_driver "$OBJ/jio_$NAME"
    z88dk-appmake +glue -b "$OBJ/jio_$NAME" --filler 0xFF --clean > /dev/null
    z88dk-appmake +rom -b "$OBJ/jio_${NAME}__.bin" -o "0_Temp/jio_$NAME.rom" -s 32768 --org 0 > /dev/null
    echo "0_Temp/jio_$NAME.rom"
}

# DENYONET: transfer code of the W5100 (denynet.asm, relocatable, copied to page 3 by DRIVES): 0_Temp/denynet.bin and
# .reloc, and 0_Temp/denynet.inc (its size and the offsets of its entries, for drv_jio.asm and p1_main.asm)
denynet() {
    z88dk-z80asm -b -m -reloc-info ${DN_DEFS:-} -O0_Temp -o=denynet.bin denynet.asm	# (DN_DEFS=-DDNDEBUG: diagnostic records)
    rm -f denynet.o
    {
        echo "DN_SIZE	equ	$(stat -c %s 0_Temp/denynet.bin)"
        for E in DnDrvTx:DN_DTX DnDrvRx:DN_DRX DnKerTx:DN_KTX DnKerRx:DN_KRX DnSlot:DN_SLOT DnSrv:DN_SRV DnLPort:DN_LPORT DnNet:DN_NET; do
            echo "${E##*:}	equ	0$(grep -E "^${E%%:*} " 0_Temp/denynet.map | sed -E 's/.*= \$([0-9A-Fa-f]+).*/\1/')h"
        done
    } > 0_Temp/denynet.inc
}

# DENYONET: ROM of 48 KB, the page 1 of flash segments 0 to 2: the ROM (page 1, kernel), then the W5100 initialization
# and DHCP (denyinit.asm, at 4000H of segment 2). No 64 KB versions.
deny_rom() {
    z88dk-z80asm -b -m -I0_Temp -O0_Temp -o=denyinit.bin denyinit.asm
    rm -f denyinit.o
    python3 - 0_Builds/jio_dos2_deny.rom 0_Temp/denyinit.bin <<'PYEOF'
import sys
rom, init = (open(f, 'rb').read() for f in sys.argv[1:3])
if len(rom) != 0x8000 or len(init) > 0x4000:
    sys.exit('dos2deny: ROM %d bytes, denyinit %d bytes' % (len(rom), len(init)))
# fixed area of block 0 at 7FECH (DN_CONF of drv_jio.asm, changed by DENYFLSH when flashing): "JIOC", MAC (that of
# the DenYoNet BIOS), JIO server 192.168.1.10:1985 (IP, TCP port big endian), 4 free bytes
conf = b'JIOC' + bytes([0x58, 0x53, 0x4D, 0x00, 0x01, 0x01, 192, 168, 1, 10, 1985 >> 8, 1985 & 255])
if rom[0x3FEC:0x4000] != b'\xff' * 20:
    sys.exit('dos2deny: code at 7FECH (fixed area of the MAC and server)')
rom = rom[:0x3FEC] + conf + rom[0x3FEC + len(conf):]
open(sys.argv[1], 'wb').write(rom + init.ljust(0x4000, b'\xff'))
print('%s: 48 KB (denyinit.asm: %d bytes)' % (sys.argv[1], len(init)))
PYEOF
    rm -f 0_Builds/jio_dos2_deny_64k.rom 0_Builds/jio_dos2_deny_64k_NMS_8220.rom
}

for ROM in "${ROMS[@]}"; do
    case "$ROM" in
        dos1)     build_rom dos1      16384 -DJIO -DIDEDOS1 dos1x.asm drv_jio.asm ;;
        dos2)     build_rom dos2      32768 -DJIO -DHYBRID p1_main.asm p3_paging.asm drv_jio.asm p0_kernel.asm ;;
        dos1safe) build_rom dos1_safe 16384 -DJIO -DJIOSAFE -DIDEDOS1 dos1x.asm drv_jio.asm ;;
        dos2safe) build_rom dos2_safe 32768 -DJIO -DJIOSAFE -DHYBRID p1_main.asm p3_paging.asm drv_jio.asm p0_kernel.asm ;;
        dos2ram)  build_ram_rom dos2_ram -DJIO -DHYBRID -DRAMROM p1_main.asm p3_paging.asm drv_jio.asm p0_kernel.asm ;;
        dos2deny) denynet
                  build_rom dos2_deny 32768 -DJIO ${DN_HYBRID:--DHYBRID} -DDENYONET p1_main.asm p3_paging.asm drv_jio.asm p0_kernel.asm
                  deny_rom ;;
    esac
done
