#!/usr/bin/env bash
set -euo pipefail

# MSX-DOS 1 boot floppy (720 KB) that starts JIO-ROM.COM, made in the USB floppy drive:
#   1. low-level format of the floppy (ufiformat), if the user answers yes (new or bad floppy)
#   2. file system written on the floppy (mtools): FAT and directory (mformat), MSX-DOS 1 boot sector, then the files
#      MSXDOS.SYS, COMMAND.COM, JIO-ROM.COM and AUTOEXEC.BAT (JIO-ROM)
# Usage: 0_MakeDisk.sh
# Environment:
#   FLOPPY_DEV   USB floppy drive (default: the TEAC drive, by its id)
#   MSXDOS1_DIR  MSXDOS.SYS, COMMAND.COM and MSXDOS1_BOOT.BIN (boot sector of a 720 KB MSX-DOS 1 floppy, the BPB
#                of mformat -f 720 is the same), default MSX-DOS1 (next to this script)
# JIO-ROM.COM: 0_Builds (built by 0_Build.sh if missing)

cd "$(dirname "$0")"

FLOPPY_DEV=${FLOPPY_DEV:-/dev/disk/by-id/usb-TEACV0.0_TEACV0.0}
MSXDOS1_DIR=${MSXDOS1_DIR:-MSX-DOS1}

[ $# -eq 0 ] || { echo "Usage: $0" >&2; exit 2; }

for F in MSXDOS.SYS COMMAND.COM MSXDOS1_BOOT.BIN; do
    [ -f "$MSXDOS1_DIR/$F" ] || { echo "$MSXDOS1_DIR/$F not found" >&2; exit 1; }
done
[ -f 0_Builds/JIO-ROM.COM ] || ./0_Build.sh

# the floppy drive only: a block device of 1.44 MB at most (no hard disk overwritten by a wrong FLOPPY_DEV)
[ -b "$FLOPPY_DEV" ] || { echo "$FLOPPY_DEV: no floppy drive" >&2; exit 1; }
DEV=$(readlink -f "$FLOPPY_DEV")
DEV_SIZE=$(blockdev --getsize64 "$DEV" 2> /dev/null || echo 0)
if [ "$DEV_SIZE" -eq 0 ] || [ "$DEV_SIZE" -gt 1474560 ]; then
    echo "$DEV: not a floppy disk (size $DEV_SIZE), nothing written" >&2
    exit 1
fi

# floppy not mounted (mount point of the desktop script, or any other)
if findmnt -rn -S "$DEV" > /dev/null; then
    echo "Unmounting $DEV"
    umount "$DEV"
fi

read -r -p "Low-level format the floppy first (new or bad floppy, about a minute)? [y/N] " ANSWER
if [[ "$ANSWER" =~ ^[yYoO] ]]; then
    echo "Formatting $DEV (720 KB)..."
    ufiformat -f 720 "$DEV"
fi

DEV_SIZE=$(blockdev --getsize64 "$DEV")
[ "$DEV_SIZE" -eq 737280 ] || { echo "$DEV: 720 KB disk expected (size $DEV_SIZE)" >&2; exit 1; }

echo "Writing the file system and the files..."
mformat -i "$DEV" -f 720 ::
dd if="$MSXDOS1_DIR/MSXDOS1_BOOT.BIN" of="$DEV" bs=512 count=1 conv=notrunc,fsync status=none
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
printf 'JIO-ROM\r\n' > "$TMP/AUTOEXEC.BAT"
# copied in the order of the boot (directory entries and clusters in this order: shorter loading)
mcopy -i "$DEV" "$MSXDOS1_DIR/MSXDOS.SYS" "$MSXDOS1_DIR/COMMAND.COM" "$TMP/AUTOEXEC.BAT" 0_Builds/JIO-ROM.COM ::
mdir -i "$DEV" ::

# all the writes done before the floppy is removed: flushed (sync of the device waits for them, no root needed unlike
# blockdev --flushbufs), then no request left in the drive
echo "Waiting for the end of the writes..."
sync "$DEV"
INFLIGHT=/sys/block/$(basename "$DEV")/inflight
if [ -r "$INFLIGHT" ]; then
    while [ "$(awk '{ print $1 + $2 }' "$INFLIGHT")" != 0 ]; do sleep 0.2; done
fi
# motor stopped (the drive and the desktop probing the new floppy would keep it spinning), media seen as removed
eject "$DEV" || echo "eject failed: wait for the drive to stop before removing the floppy" >&2
echo "Done: MSX-DOS 1 boot floppy, AUTOEXEC.BAT starts JIO-ROM.COM (the floppy can be removed)"
