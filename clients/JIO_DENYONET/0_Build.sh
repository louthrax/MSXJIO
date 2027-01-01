#!/usr/bin/env bash
set -euo pipefail

# DENYJIO.ROM: flash image of the DenYoNet cartridge that boots MSX-DOS 2 from the JIO server through the network,
# without floppy disk (jiodeny.asm). 48 KB, 3 blocks of 16 KB (page 1 of the flash segments 0 to 2):
#   0: DenYoNet BIOS (DenYoNet project, built with EXTENSION: below 6000H), then the extension jiodeny.asm at 6000H
#      (INIT, H_STKE hook, loader.asm)
#   1, 2: the JIO MSX-DOS 2 ROM run in RAM (clients/JIO_MSX-DOS, target dos2ram) and its kernel
# The network code and the symbols of the ROM are those of JIO-ROM.COM (clients/JIO_ROM, built first).
# Usage: 0_Build.sh [--server <a.b.c.d>[:<port>]] [--bios <DenYoNet BIOS>]
#   --server   JIO server (default 192.168.1.10:1985), built in the flash image (changed when flashing by the /server:
#              option of DENYOROM: FLASHJIO <a.b.c.d>[:<port>])
#   --bios     default: ../../../DenYoNet/0_Builds/DENYTCP.ROM
# 0_Builds: DENYJIO.ROM, DENYOROM.COM (flash loader), FLASHJIO.BAT (FLASHJIO [<server> [<slot>]]: boot with ESC held first).
# 0_Temp: intermediate files, and DENYTEST.ROM: test image for openMSX (ASCII16 mapper in slot 1, test BIOS
# teststub.asm, UNAPI implementation faked by a Tcl script)

cd "$(dirname "$0")"

SERVER=192.168.1.10:1985
BIOS=../../../DenYoNet/0_Builds/DENYTCP.ROM
while [ $# -gt 0 ]; do
    case "$1" in
        --server) SERVER=$2; shift 2 ;;
        --bios)   BIOS=$2; shift 2 ;;
        *)        echo "Usage: $0 [--server <a.b.c.d>[:<port>]] [--bios <DenYoNet BIOS>]" >&2; exit 2 ;;
    esac
done
[ -f "$BIOS" ] || { echo "$BIOS not found: build the DenYoNet project first" >&2; exit 1; }

OBJ=0_Temp
rm -rf "$OBJ" ./0_Builds
mkdir -p "$OBJ" ./0_Builds

# JIO-ROM.COM built: ROM run in RAM, network code, symbols of the ROM
../JIO_ROM/0_Build.sh > /dev/null
cp ../JIO_ROM/0_Temp/netrom.bin ../JIO_ROM/0_Temp/netrom.reloc ../JIO_ROM/0_Temp/romsyms.inc "$OBJ"/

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
z88dk-z80asm -b -O"$OBJ" -o=teststub.bin teststub.asm
image "$OBJ/DENYTEST.ROM" "$OBJ/teststub.bin" -DTEST
python3 -c "import sys; d=open(sys.argv[1],'rb').read(); open(sys.argv[1],'wb').write(d.ljust(0x10000,b'\xff'))" "$OBJ/DENYTEST.ROM"

cp "$(dirname "$BIOS")/DENYOROM.COM" ./0_Builds/
printf 'DENYOROM DENYJIO.ROM %%2 /server:%%1\r\n' > ./0_Builds/FLASHJIO.BAT
python3 -c "import sys; d=open(sys.argv[1],'rb').read(); sys.exit(0 if d.count(b'JIOSRV') == 1 else 'JIOSRV mark: %d' % d.count(b'JIOSRV'))" ./0_Builds/DENYJIO.ROM
echo "Server: $(awk '/SERVER_IP/ {printf "%s.", $3} /SERVER_PORT/ {printf ":%s", $3}' "$OBJ/server.inc" | sed 's/\.:/:/')"
ls -l ./0_Builds
