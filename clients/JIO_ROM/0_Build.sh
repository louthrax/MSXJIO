#!/usr/bin/env bash
set -euo pipefail

# JIO-ROM.COM (JIO MSX-DOS 2 ROM started on a MSX-DOS 1 computer, ROM in a segment of the memory mapper)
# The ROM run in RAM is built by clients/JIO_MSX-DOS (target dos2ram, drv_jio_c.asm used as is: see its 0_Build.sh for
# the IAR compiler step), then included in JIO-ROM.COM.
# JIO-ROM.COM in 0_Builds, intermediate files in 0_Temp

cd "$(dirname "$0")"

OBJ=0_Temp
rm -rf "$OBJ" ./0_Builds
mkdir -p "$OBJ" ./0_Builds

../JIO_MSX-DOS/0_Build.sh dos2ram --no-iar > /dev/null

# network link (U option): network code (relocatable), addresses of the serial routines of the ROM it replaces
# netrom.bin: through the UNAPI (JIO-ROM.COM, DENYJIO.ROM), netrom_direct.bin: direct access to the W5100 of the
# DenYoNet (DENYJIOD.ROM of clients/JIO_DENYONET)
for N in netrom netrom_direct; do
    OPT=; [ $N = netrom ] || OPT=-DNET_DIRECT
    z88dk-z80asm -b -m -reloc-info $OPT -O"$OBJ" -o=$N.bin netrom.asm
    rm -f netrom.o
    # fields of netrom.asm at the offsets of ramrom_boot.asm (NETROM_*)
    for V in UnapiSlot:SLOT UnapiAddr:ENTRY NetIP:IP NetPort:PORT NetOldHook:OLDHOOK NetDirect:DIRECT; do
        ADDR=$(grep -E "^${V%%:*} " "$OBJ/$N.map" | sed -E 's/.*= \$([0-9A-Fa-f]+).*/\1/')
        WANT=$(grep -E "^NETROM_${V##*:}[[:space:]]" ../../common/ramrom_boot.asm | awk '{print $3}')
        if [ $((0x$ADDR)) -ne $((WANT)) ]; then
            echo "netrom.asm: ${V%%:*} at $ADDR, NETROM_${V##*:} is $WANT in ramrom_boot.asm" >&2
            exit 1
        fi
    done
done
MAP=../JIO_MSX-DOS/0_Temp/dos2_ram/jio_dos2_ram.map
for S in J_TXSEG:ROM_J_TXSEG J_RX1:ROM_J_RX1 vJIOTransmit:ROM_TX bJIOReceive:ROM_RX; do
    ADDR=$(grep -E "^${S%%:*} " "$MAP" | sed -E 's/.*= \$([0-9A-Fa-f]+).*/\1/')
    [ -n "$ADDR" ] || { echo "${S%%:*} not found in $MAP" >&2; exit 1; }
    echo "${S##*:}	equ	0${ADDR}h"
done > "$OBJ/romsyms.inc"

z88dk-z80asm -b -d -l -m -O"$OBJ" -o=JIO-ROM.COM jiorom.asm
cp "$OBJ/JIO-ROM.COM" ./0_Builds/
echo "0_Builds/JIO-ROM.COM"
