#!/bin/bash
# patch-vendor-dtb.sh <dtb.bin> [out.bin]
#
# Add the PM7250B Type-C / VBUS / vph_pwr nodes to the Rubik Pi 3 vendor base
# DTB inside a QDL dtb.bin image. The patched DTBs are written back at their
# original offsets; the rest of the image is untouched.
#
# Requires: python3, dtc, fdtoverlay (device-tree-compiler), a-overlay.dtso.

set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
IN="${1:?usage: $0 <dtb.bin> [out.bin]}"
OUT="${2:-${IN%.bin}.patched.bin}"
OVERLAY="${OVERLAY:-${HERE}/a-overlay.dtso}"

[ -f "$IN" ] || { echo "missing input: $IN" >&2; exit 1; }
[ -f "$OVERLAY" ] || { echo "missing overlay: $OVERLAY" >&2; exit 1; }
for t in python3 dtc fdtoverlay; do command -v "$t" >/dev/null || { echo "missing $t" >&2; exit 1; }; done

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

echo "== locating FDT blobs in $IN"
python3 - "$IN" "$WORK" <<'PY'
import os, struct, sys
data = open(sys.argv[1], 'rb').read()
out = sys.argv[2]
blobs = []
off = 0
while True:
    i = data.find(b'\xd0\x0d\xfe\xed', off)
    if i < 0:
        break
    total = struct.unpack('>I', data[i + 4:i + 8])[0] if i + 8 <= len(data) else 0
    if 0x100 <= total <= len(data) - i:
        blobs.append((i, total))
        open(os.path.join(out, f'blob{len(blobs)}.dtb'), 'wb').write(data[i:i + total])
        off = i + total
    else:
        off = i + 4
with open(os.path.join(out, 'blobs.txt'), 'w') as f:
    for n, (o, s) in enumerate(blobs):
        f.write(f'{n + 1} {o} {s}\n')
print(f'found {len(blobs)} FDT blob(s)')
PY

[ -s "$WORK/blobs.txt" ] || { echo "no FDT blobs found" >&2; exit 1; }

BASE_IDX=""
while read -r idx off size; do
    if dtc -I dtb -O dts "$WORK/blob${idx}.dtb" 2>/dev/null |
        grep -q 'model = "Thundercomm, Inc. RUBIK Pi 3"'; then
        BASE_IDX="$idx"; BASE_OFF="$off"; BASE_SIZE="$size"
        break
    fi
done < "$WORK/blobs.txt"

if [ -z "$BASE_IDX" ]; then
    echo "Rubik Pi 3 model not found; falling back to blob 5" >&2
    read -r BASE_IDX BASE_OFF BASE_SIZE < <(
        awk '$1 == 5 { print $1, $2, $3 }' "$WORK/blobs.txt"
    )
fi
[ -n "$BASE_IDX" ] || { echo "no base DTB selected" >&2; exit 1; }
echo "== base: blob $BASE_IDX offset $BASE_OFF size $BASE_SIZE"

# slot end = next blob offset, or end of image
SLOT_END="$(awk -v idx="$BASE_IDX" -v fsize="$(stat -c%s "$IN")" '
    $1 == idx { if (getline nxt > 0) { split(nxt, a, " "); print a[2] } else print fsize; exit }
' "$WORK/blobs.txt")"
[ -n "$SLOT_END" ] || SLOT_END="$(stat -c%s "$IN")"
SLOT_SIZE=$((SLOT_END - BASE_OFF))

echo "== applying overlay"
dtc -@ -I dts -O dtb -o "$WORK/a-overlay.dtbo" "$OVERLAY"
fdtoverlay -i "$WORK/blob${BASE_IDX}.dtb" -o "$WORK/merged.dtb" "$WORK/a-overlay.dtbo"
NEW_SIZE="$(stat -c%s "$WORK/merged.dtb")"
echo "== merged DTB: $NEW_SIZE bytes, slot: $SLOT_SIZE bytes"
[ "$NEW_SIZE" -le "$SLOT_SIZE" ] || { echo "merged DTB does not fit the slot" >&2; exit 1; }

echo "== writing $OUT"
cp "$IN" "$OUT"
dd if="$WORK/merged.dtb" of="$OUT" bs=1 seek="$BASE_OFF" conv=notrunc status=none
if [ "$NEW_SIZE" -lt "$SLOT_SIZE" ]; then
    dd if=/dev/zero of="$OUT" bs=1 seek=$((BASE_OFF + NEW_SIZE)) \
        count=$((SLOT_SIZE - NEW_SIZE)) conv=notrunc status=none
fi

echo "== verifying"
dd if="$OUT" of="$WORK/check.dtb" bs=1 skip="$BASE_OFF" count="$NEW_SIZE" status=none
dtc -I dtb -O dts "$WORK/check.dtb" 2>/dev/null |
    grep -E 'model =|typec@1500|usb-vbus-regulator@1100|regulator-vph-pwr' |
    head -6
sha256sum "$IN" "$OUT"
