#!/usr/bin/env bash
set -euo pipefail

# JIO-ROM.CAS (tape version of JIO-ROM.COM, MSX without MSX-DOS: CLOAD"run then RUN, i.e. SHIFT+F2, F5, F5)
# The ROM run in RAM is built by clients/JIO_MSX-DOS (target dos2ram, drv_jio_c.asm used as is: see its 0_Build.sh for
# the IAR compiler step).
# Tape image: BASIC file run (loader, jiocas.asm, at TAPE_ADR), then two data blocks read by the loader: ROM and
# kernel, 16 KB each, compressed (BitBuster, bitbuster.py): length, compressed data, 16-bit sum of the compressed
# bytes. The decompression in place in the segment is checked with the model of the depacker. Each block starts with
# the CAS header, at a multiple of 8.
# JIO-CAS.CAS: BASIC file run only, with jioboot.asm, which reads the loader (same loader assembled with SERVER) from
# the JIO server (COMMAND_LOADER), which reads the ROM and its kernel from it (COMMAND_BIN): JIO-CAS.BIN (ROM run in
# RAM, 32 KB, the 16-bit sums of the ROM and of the kernel, then the loader and its 16-bit sum), built in the server.
# JIO-ROM.CAS: the loader is compressed (BitBuster): the BLOAD image is the compressed loader then unpack.asm, which
# unpacks it to TAPE_ADR and starts it (pack_loader). JIO-CAS.CAS: the BLOAD image is jioboot.asm, ending below
# TAPE_ADR. It is in the BASIC file run, after the program (10 DEFUSR=...:IF USR(0) THEN END) and cload.asm, which
# copies it to its address and starts it (basic_file): one file to load (CLOAD has no ,R: RUN typed once it is loaded,
# no hurry).
# JIO-CAS_AUDIO.CAS: JIO-CAS.CAS for an audio player (the server, a phone...), not for a tape: no STOP asked.
# JIO-ROM.CAS, JIO-CAS.CAS, JIO-CAS_AUDIO.CAS, JIO-CAS.BIN in 0_Builds, intermediate files in 0_Temp

cd "$(dirname "$0")"

OBJ=0_Temp
rm -rf "$OBJ" ./0_Builds
mkdir -p "$OBJ" ./0_Builds

../JIO_MSX-DOS/0_Build.sh dos2ram --no-iar > /dev/null

# BLOAD image of a loader (directory with JIOCAS.BIN and JIOCAS.map): JIOCAS.BLD (start, end and execution addresses,
# compressed loader, unpack.asm ending just below TAPE_ADR), decompression checked with the model of the depacker
pack_loader() { # directory
    python3 - "$1" "$(awk '/^TAPE_ADR / { print strtonum("0x" substr($3,2)) }' "$1/JIOCAS.map")" "$(pwd)" <<'PYEOF'
import struct, subprocess, sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[3])
import bitbuster
d, tape = sys.argv[1], int(sys.argv[2])
loader = open(d + '/JIOCAS.BIN', 'rb').read()
packed = bitbuster.encode(loader)
def stub(pack, start):
    subprocess.run(['z88dk-z80asm', '-b', '-O' + d, '-o=UNPACK.BIN', '-DTAPE_ADR=%d' % tape, '-DPACK_ADR=%d' % pack,
                    '-DSTUB_ADR=%d' % start, 'unpack.asm'], check=True)
    return open(d + '/UNPACK.BIN', 'rb').read()
size = len(stub(0, 0))
pack = tape - size - len(packed)
code = stub(pack, pack + len(packed))
mem = bytearray(0x10000)
mem[pack:pack + len(packed)] = packed
end = bitbuster.depack(mem, pack, tape)
if end != tape + len(loader) or mem[tape:end] != loader:
    sys.exit('loader: decompression failed')
body = packed + code
open(d + '/JIOCAS.BLD', 'wb').write(struct.pack('<HHH', pack, pack + len(body) - 1, pack + len(packed)) + body)
print('loader: %d -> %d bytes (+ %d bytes to unpack it)' % (len(loader), len(packed), len(code)))
PYEOF
}

# Data of the BASIC file run with a BLOAD image (start, end and execution addresses, code): CLOAD"run, then RUN
basic_file() { # BLOAD image, output
    python3 - "$1" "$2" <<'PYEOF'
import os, struct, subprocess, sys
d = os.path.dirname(sys.argv[1])
image = open(sys.argv[1], 'rb').read()
start, last, execute = struct.unpack('<HHH', image[:6])
body = image[6:]
# line 10 DEFUSR=PEEK(&HF676)+256*PEEK(&HF677)+n:IF USR(0) THEN END (tokens as MSX BASIC stores them, at 8001H: link,
# line number, tokens, end 00H; no variable: MSX2 BASIC puts them right after the program, over the code), end of the
# program (link 0000H), cload.asm at n, the BLOAD image, then zeros: CLOAD stops after a run of zeros (CSAVE adds 7
# after the 3 of the end of the program: 10), a run of 3 is read on (end of the program), none longer in the code
line = bytearray.fromhex('0A 00 97 DD EF FF 97 28 0C 76 F6 29 F1 1C 00 01 F3 FF 97 28 0C 77 F6 29 F1 0F 00 3A 8B 20 DD 28 11 29 20 DA 20 81 00')
n = 2 + len(line) + 2
line[line.index(bytes.fromhex('F1 0F 00')) + 2] = n
prog = struct.pack('<H', 0x8001 + 2 + len(line)) + line + bytes(2)
def prologue(size):
    subprocess.run(['z88dk-z80asm', '-b', '-O' + d, '-o=CLOAD.BIN', '-DBODY_OFS=%d' % (n + size), '-DBODY_ADR=%d' % start,
                    '-DBODY_LEN=%d' % len(body), '-DEXEC_ADR=%d' % execute, 'cload.asm'], check=True)
    return open(d + '/CLOAD.BIN', 'rb').read()
code = prologue(len(prologue(0)))
if bytes(4) in code + body:
    sys.exit('BASIC file run: 4 zeros in a row in the code (end of CLOAD)')
if 0x8001 + n + len(code) + len(body) >= start:
    sys.exit('BASIC file run: overlaps the BLOAD image')
open(sys.argv[2], 'wb').write(prog + code + body + bytes(10))
print('BASIC file run: %d bytes' % (len(prog) + len(code) + len(body)))
PYEOF
}

z88dk-z80asm -b -d -l -m -O"$OBJ" -o=JIOCAS.BIN jiocas.asm
pack_loader "$OBJ"
basic_file "$OBJ/JIOCAS.BLD" "$OBJ/JIOCAS.CLD"
python3 - "$OBJ/JIOCAS.BIN" ../JIO_MSX-DOS/0_Temp/jio_dos2_ram.rom ./0_Builds/JIO-ROM.CAS \
    "$(awk '/^TAPE_ADR / { print strtonum("0x" substr($3,2)) }' "$OBJ/JIOCAS.map")" \
    "$(awk '/^PACK_END / { print strtonum("0x" substr($3,2)) }' "$OBJ/JIOCAS.map")" "$(pwd)" <<'PYEOF'
import struct, sys
sys.dont_write_bytecode = True
sys.path.insert(0, sys.argv[6])
import bitbuster
loader = open(sys.argv[1], 'rb').read()
rom = open(sys.argv[2], 'rb').read()
start = int(sys.argv[4])
pack_end = int(sys.argv[5])
header = bytes([0x1F, 0xA6, 0xDE, 0xBA, 0xCC, 0x13, 0x7D, 0x74])
cas = bytearray()
def block(data):
    cas.extend(header)
    cas.extend(data)
    cas.extend(bytes(-len(cas) % 8))
# BASIC file run with the loader (CLOAD"run: SHIFT+F2 then F5, then RUN: F5)
block(bytes([0xD3] * 10) + b'run   ')
block(open(sys.argv[1][:-4] + '.CLD', 'rb').read())
for name, data in (('ROM', rom[:16384]), ('kernel', rom[16384:32768])):
    packed = bitbuster.encode(data)
    # decompression in place: compressed data up to pack_end, output at 8000H
    mem = bytearray(0x10000)
    mem[pack_end - len(packed):pack_end] = packed
    end = bitbuster.depack(mem, pack_end - len(packed), 0x8000)
    if end != 0xC000 or mem[0x8000:0xC000] != data:
        sys.exit(name + ': decompression in place failed (increase PACK_END of jiocas.asm)')
    print('%s: %d -> %d bytes' % (name, len(data), len(packed)))
    block(struct.pack('<H', len(packed)) + packed + struct.pack('<H', sum(packed) & 0xFFFF))
open(sys.argv[3], 'wb').write(cas)
PYEOF
echo "0_Builds/JIO-ROM.CAS"

mkdir -p "$OBJ/server"
z88dk-z80asm -b -d -l -m -DSERVER -O"$OBJ/server" -o=JIOCAS.BIN jiocas.asm
TAPE_ADR=$(awk '/^TAPE_ADR / { print strtonum("0x" substr($3,2)) }' "$OBJ/server/JIOCAS.map")
# jioboot.asm, ending just below TAPE_ADR: BLOAD image <name>.BLD, then the data of the BASIC file run <name>.CLD
make_boot() { # name, options of the assembler
    python3 - "$OBJ/server" "$TAPE_ADR" "$@" <<'PYEOF'
import struct, subprocess, sys
d, tape, name, options = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4:]
def boot(start):
    subprocess.run(['z88dk-z80asm', '-b', '-m', '-O' + d, '-o=%s.BIN' % name, '-DTAPE_ADR=%d' % tape, '-DBOOT_ADR=%d' % start]
                   + options + ['jioboot.asm'], check=True)
    return open('%s/%s.BIN' % (d, name), 'rb').read()
start = tape - len(boot(0))
code = boot(start)
open('%s/%s.BLD' % (d, name), 'wb').write(struct.pack('<HHH', start, start + len(code) - 1, start) + code)
print('%s: %d bytes' % (name, len(code)))
PYEOF
    basic_file "$OBJ/server/$1.BLD" "$OBJ/server/$1.CLD"
}
make_boot JIOBOOT
make_boot JIOBOOT_AUDIO -DAUDIO
python3 - "$OBJ/server/JIOCAS.BIN" ../JIO_MSX-DOS/0_Temp/jio_dos2_ram.rom ./0_Builds/JIO-CAS.BIN \
    "$OBJ/server/JIOBOOT.CLD" ./0_Builds/JIO-CAS.CAS "$OBJ/server/JIOBOOT_AUDIO.CLD" ./0_Builds/JIO-CAS_AUDIO.CAS <<'PYEOF'
import struct, sys
loader = open(sys.argv[1], 'rb').read()
rom = open(sys.argv[2], 'rb').read()
header = bytes([0x1F, 0xA6, 0xDE, 0xBA, 0xCC, 0x13, 0x7D, 0x74])
# BASIC file run with jioboot.asm (CLOAD"run: SHIFT+F2 then F5, then RUN: F5)
for cld, out in ((sys.argv[4], sys.argv[5]), (sys.argv[6], sys.argv[7])):
    cas = bytearray()
    for data in (bytes([0xD3] * 10) + b'run   ', open(cld, 'rb').read()):
        cas.extend(header)
        cas.extend(data)
        cas.extend(bytes(-len(cas) % 8))
    open(out, 'wb').write(cas)
# BIN: ROM, kernel, their 16-bit sums (COMMAND_BIN), then the loader and its 16-bit sum (COMMAND_LOADER: the server
# sends the loader of its built-in BIN, whatever BIN is chosen)
open(sys.argv[3], 'wb').write(rom[:32768] + struct.pack('<HH', sum(rom[:16384]) & 0xFFFF, sum(rom[16384:32768]) & 0xFFFF)
                              + loader + struct.pack('<H', sum(loader) & 0xFFFF))
print('JIO-CAS: loader %d bytes (from the server)' % len(loader))
PYEOF
echo "0_Builds/JIO-CAS.CAS, 0_Builds/JIO-CAS_AUDIO.CAS, 0_Builds/JIO-CAS.BIN"

# The server embeds 0_Builds/JIO-CAS.BIN (COMMAND_BIN, served to JIO-CAS.CAS when no other BIN is chosen;
# COMMAND_LOADER: the loader at its end, always from the built-in BIN) and 0_Builds/JIO-CAS_AUDIO.CAS (played on the
# audio output by the graphical server: no tape player, no STOP asked) straight from here: server/Bin.qrc, Cas.qrc
