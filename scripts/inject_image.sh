#!/bin/bash
# Injects the finished guest image into an already-built base IPA.
set -euo pipefail

IPA="${1:?usage: inject_image.sh BASE.ipa IMAGE.qcow2 OUT.ipa}"
IMAGE="${2:?missing image}"
OUT="${3:?missing output}"
DEST_NAME="${4:-Win11ARM.qcow2}"
WORK="${WORK:-.inject-work}"

rm -rf "$WORK"
mkdir -p "$WORK/unpacked"
cd "$WORK/unpacked"
unzip -q "$IPA"

APP=$(find Payload -maxdepth 3 -name '*.app' -type d | head -1)
if [ -z "$APP" ]; then
  echo "FATAL: no .app found in IPA" >&2
  exit 1
fi
echo "app=$APP"
cp "$IMAGE" "$APP/$DEST_NAME"
ls -lh "$APP/$DEST_NAME"

rm -f "$OUT"
zip -q -r "$OUT" Payload -x '._*' '.DS_Store' '__MACOSX*'
shasum -a 256 "$OUT" > "$OUT.sha256"
ls -lh "$OUT"
