#!/usr/bin/env bash
set -euo pipefail

# DenYoNet cartridge (Sunrise, W5100 Ethernet chip): its TCP/IP UNAPI BIOS and flash loader (Konamiman's, fixed and
# faster: denyonet/, see README.md), and the flash images that boot MSX-DOS 2 from the JIO server through the network,
# without floppy disk (jiodeny.asm).
# DENYJIO.ROM: 48 KB, 3 blocks of 16 KB (page 1 of the flash segments 0 to 2):
#   0: DenYoNet BIOS (denyonet/denyotcp.asm, built with EXTENSION: below 6000H), then the extension jiodeny.asm at
#      6000H (INIT, H_STKE hook, loader.asm)
#   1, 2: the JIO MSX-DOS 2 ROM run in RAM (clients/JIO_MSX-DOS, target dos2ram) and its kernel
# The network code and the symbols of the ROM are those of JIO-ROM.COM (clients/JIO_ROM, built first).
# DENYJIOD.ROM: the same with the direct access to the W5100 (netdirect.asm of clients/JIO_ROM, TCP state, send and
#   receive without the UNAPI: faster, about 25 %), only for a DenYoNet in a primary slot not expanded (else through the
#   UNAPI as DENYJIO.ROM), TPA 512 bytes smaller.
# Usage: 0_Build.sh [--server <a.b.c.d>[:<port>]]
#   --server   JIO server (default 192.168.1.10:1985), built in the flash images (changed when flashing by the
#              /server: option of DENYOROM, see README.md)
# Needs sjasmplus (DenYoNet BIOS, DENYOROM) and z88dk-z80asm (JIO).
# 0_Builds: DENYJIO.ROM, DENYJIOD.ROM (network boot images), DENYTCP.ROM (BIOS alone), DENYOROM.COM (flash
#   loader), DENYINIT.COM; openMSX/*_flash.rom: the images as the whole flash (DenYoNet device of myOpenMSX).
#   Flashing: boot with ESC held first (README.md).
# 0_Temp: intermediate files, and DENYTEST.ROM: test image for openMSX (ASCII16 mapper in slot 1, test BIOS
# teststub.asm, UNAPI implementation faked by a Tcl script)

cd "$(dirname "$0")"

SERVER=192.168.1.10:1985
while [ $# -gt 0 ]; do
    case "$1" in
        --server) SERVER=$2; shift 2 ;;
        *)        echo "Usage: $0 [--server <a.b.c.d>[:<port>]]" >&2; exit 2 ;;
    esac
done

OBJ=0_Temp
rm -rf "$OBJ" ./0_Builds
mkdir -p "$OBJ" ./0_Builds

# DenYoNet BIOS and flash loader (sjasmplus). First, the sources without the changes must give back the files of
# Konamiman (denyonet/original/).
asm() { # asm <source> <output> [defines...]
    local SRC=$1 OUT=$2; shift 2
    sjasmplus --nologo --msg=war "$@" --raw="$OUT" --lst="${OUT%.*}.lst" "denyonet/$SRC"
}
asm denyotcp.asm "$OBJ/original.rom" -DORIGINAL=1
cmp "$OBJ/original.rom" denyonet/original/denyotcp.rom
asm denyotcp.asm "$OBJ/original2.rom" -DORIGINAL=1 -DNO_INIT_BOOT=1
cmp "$OBJ/original2.rom" denyonet/original/denytcp2.rom
asm denyorom.asm "$OBJ/original.com" -DORIGINAL=1
cmp "$OBJ/original.com" denyonet/original/denyorom.com
echo "DenYoNet sources without the changes: same files as denyonet/original/"
asm denyotcp.asm "$OBJ/DENYTCP.ROM"
asm denyorom.asm "$OBJ/DENYOROM.COM"
cp "$OBJ/DENYTCP.ROM" "$OBJ/DENYOROM.COM" ./0_Builds/
cp denyonet/original/denyinit.com ./0_Builds/DENYINIT.COM
BIOS="$OBJ/DENYTCP.ROM"

# JIO-ROM.COM built: ROM run in RAM, network code, symbols of the ROM
../JIO_ROM/0_Build.sh > /dev/null
cp ../JIO_ROM/0_Temp/netrom{,_direct}.{bin,reloc} ../JIO_ROM/0_Temp/romsyms.inc "$OBJ"/

# server
python3 - "$SERVER" > "$OBJ/server.inc" <<'PYEOF'
import sys
host, _, port = sys.argv[1].partition(':')
ip = [int(x) for x in host.split('.')]
port = int(port or 1985)
if len(ip) != 4 or not all(0 <= x <= 255 for x in ip) or not 0 < port < 65536:
    sys.exit('invalid server: ' + sys.argv[1])
for i, x in enumerate(ip):
    print('SERVER_IP%d\tequ\t%d' % (i, x))
print('SERVER_PORT\tequ\t%d' % port)
PYEOF

# flash image: block 0 (BIOS, extension at 6000H), blocks 1 and 2 (ROM, kernel)
image() { # output, BIOS, assembler options
    local OUT=$1 B=$2; shift 2
    z88dk-z80asm -b -m "$@" -O"$OBJ" -o=loader.bin loader.asm
    # boot code (copied to BOOT_ADR by StartBoot) below the loader
    sym() { grep -E "^$1 " "$OBJ/loader.map" | sed -E 's/.*= \$([0-9A-Fa-f]+).*/\1/'; }
    END=$(( 0xC400 + 0x$(sym BootCodeEnd) - 0x$(sym BootCode) )); LDR=$(( 0x$(sym LOADER_ADR) ))
    if [ $END -gt $LDR ] || [ $((0x$(sym LOADER_ADR))) -ne $((0x$(grep -E '^LOADER_ADR' jiodeny.asm | awk '{print $3}' | tr -d h))) ]; then
        printf 'boot code up to %04X, LOADER_ADR %04X (loader.asm, jiodeny.asm)\n' $END $LDR >&2
        exit 1
    fi
    printf 'loader: %04X-%04X (boot code up to %04X)\n' $LDR $(( 0x$(sym LoaderEnd) )) $END
    z88dk-z80asm -b -m "$@" -O"$OBJ" -o=jiodeny.bin jiodeny.asm
    python3 - "$B" "$OBJ/jiodeny.bin" ../JIO_MSX-DOS/0_Temp/jio_dos2_ram.rom "$OUT" <<'PYEOF'
import sys
bios, ext, rom = (open(f, 'rb').read() for f in sys.argv[1:4])
if len(bios) > 0x2000:
    sys.exit('BIOS over 6000H (%d bytes)' % len(bios))
if bios[:2] != b'AB' or len(ext) > 0x2000 or ext[:2] != b'EX' or len(rom) != 0x8000:
    sys.exit('invalid BIOS, extension or ROM')
block0 = bios.ljust(0x2000, b'\xff') + ext.ljust(0x2000, b'\xff')
open(sys.argv[4], 'wb').write(block0 + rom)
print('%s: BIOS %d bytes, extension %d bytes (%d free)' % (sys.argv[4], len(bios), len(ext), 0x2000 - len(ext)))
PYEOF
}

image ./0_Builds/DENYJIO.ROM "$BIOS"
image ./0_Builds/DENYJIOD.ROM "$BIOS" -DNET_DIRECT	# direct access to the W5100 (DenYoNet in a primary slot)
z88dk-z80asm -b -O"$OBJ" -o=teststub.bin teststub.asm
image "$OBJ/DENYTEST.ROM" "$OBJ/teststub.bin" -DTEST
python3 -c "import sys; d=open(sys.argv[1],'rb').read(); open(sys.argv[1],'wb').write(d.ljust(0x10000,b'\xff'))" "$OBJ/DENYTEST.ROM"

for R in DENYJIO DENYJIOD; do
    python3 -c "import sys; d=open(sys.argv[1],'rb').read(); sys.exit(0 if d.count(b'JIOSRV') == 1 else 'JIOSRV mark: %d' % d.count(b'JIOSRV'))" ./0_Builds/$R.ROM
done
echo "Server: $(awk '/SERVER_IP/ {printf "%s.", $3} /SERVER_PORT/ {printf ":%s", $3}' "$OBJ/server.inc" | sed 's/\.:/:/')"
ls -l ./0_Builds

# openMSX (DenYoNet device of myOpenMSX, linear flash: segment N at N * 32 KB, the blocks of 16 KB in the second
# half of their segment, as DENYOROM writes them)
mkdir -p ./0_Builds/openMSX
for R in DENYJIO DENYJIOD; do
    python3 -c "
import sys
d=open(sys.argv[1],'rb').read()
f=bytearray(b'\xff'*0x80000)
for i in range(0,len(d),0x4000): f[i*2+0x4000:i*2+0x8000]=d[i:i+0x4000].ljust(0x4000,b'\xff')
open(sys.argv[2],'wb').write(f)" ./0_Builds/$R.ROM ./0_Builds/openMSX/${R}_flash.rom
done
