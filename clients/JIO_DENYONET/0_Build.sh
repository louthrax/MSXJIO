#!/usr/bin/env bash
set -euo pipefail

# DenYoNet cartridge (Sunrise, W5100 Ethernet chip): its TCP/IP UNAPI BIOS and flash loader (Konamiman's, fixed and
# faster: denyonet/, see README.md), and DENYDOS2.ROM, the MSX-DOS 2 ROM of JIO for the DenYoNet.
# DENYDOS2.ROM: 48 KB (clients/JIO_MSX-DOS, target dos2deny): disk ROM whose drives are on the JIO server, W5100 driven
#   directly, without UNAPI nor DenYoNet BIOS. Blocks: 0 the disk ROM (page 1), 1 the kernel, 2 the W5100
#   initialization and DHCP. MAC address and server at a fixed place: 7FECH of block 0, "JIOC", MAC, server IP, TCP
#   port (big endian).
# Usage: 0_Build.sh [--server <a.b.c.d>[:<port>]]
#   --server   JIO server (default 192.168.1.10:1985), built in DENYDOS2.ROM (changed when flashing by the /server:
#              option of DENYFLSH, see README.md)
# Needs sjasmplus (DenYoNet BIOS) and z88dk-z80asm (JIO, DENYFLSH).
# 0_Builds: DENYDOS2.ROM, DENYTCP.ROM (original BIOS, fixed), DENYFLSH.COM (flash writer, denyflsh.asm), DENYINIT.COM;
#   openMSX/DENYDOS2_flash.rom: the image as the whole flash (DenYoNet device of myOpenMSX).
#   Flashing: boot with ESC held first (README.md).
# 0_Temp: intermediate files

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
echo "DenYoNet sources without the changes: same files as denyonet/original/"
asm denyotcp.asm "$OBJ/DENYTCP.ROM"
cp "$OBJ/DENYTCP.ROM" ./0_Builds/
z88dk-z80asm -b -m -O"$OBJ" -o=DENYFLSH.COM denyflsh.asm
rm -f denyflsh.o
cp "$OBJ/DENYFLSH.COM" ./0_Builds/
cp denyonet/original/denyinit.com ./0_Builds/DENYINIT.COM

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

# MSX-DOS 2 ROM of the DenYoNet, server at 7FF6H
../JIO_MSX-DOS/0_Build.sh dos2deny --no-iar > /dev/null
python3 - ../JIO_MSX-DOS/0_Builds/jio_dos2_deny.rom "$OBJ/server.inc" ./0_Builds/DENYDOS2.ROM <<'PYEOF'
import sys
rom = bytearray(open(sys.argv[1], 'rb').read())
v = dict(l.split('\tequ\t') for l in open(sys.argv[2]).read().split('\n') if l)
if len(rom) != 0xC000 or rom[:2] != b'AB' or rom[0x3FEC:0x3FF0] != b'JIOC':
    sys.exit('invalid jio_dos2_deny.rom (48 KB, "JIOC" at 7FECH)')
port = int(v['SERVER_PORT'])
rom[0x3FF6:0x3FFC] = bytes([int(v['SERVER_IP%d' % i]) for i in range(4)] + [port >> 8, port & 255])
open(sys.argv[3], 'wb').write(rom)
PYEOF
echo "Server: $(awk '/SERVER_IP/ {printf "%s.", $3} /SERVER_PORT/ {printf ":%s", $3}' "$OBJ/server.inc" | sed 's/\.:/:/')"
ls -l ./0_Builds

# openMSX (DenYoNet device of myOpenMSX, linear flash: segment N at N * 32 KB, the blocks of 16 KB in the second
# half of their segment, as DENYFLSH writes them)
mkdir -p ./0_Builds/openMSX
python3 -c "
import sys
d=open(sys.argv[1],'rb').read()
f=bytearray(b'\xff'*0x80000)
for i in range(0,len(d),0x4000): f[i*2+0x4000:i*2+0x8000]=d[i:i+0x4000].ljust(0x4000,b'\xff')
open(sys.argv[2],'wb').write(f)" ./0_Builds/DENYDOS2.ROM ./0_Builds/openMSX/DENYDOS2_flash.rom
