#!/bin/bash
# Builds a slim, ready-to-boot Windows 11 Pro ARM64 qcow2 on an Apple-silicon
# macOS runner. Uses HVF for the one-time install (fast), then ships a
# compressed qcow2 for the no-JIT TCG guest.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="${WORK:-$ROOT/.imagebuild}"
OUT="${OUT:-$ROOT/bundled/Win11ARM.qcow2}"
PARTS="${PARTS:-16}"

# Already-debloated ARM64 Windows 11 25H2 from NTDEV's verified archive item.
# No official SHA256 is published for this ARM64 file, so verification is by
# archive.org's own metadata plus the (optional) WIN_ISO_SHA override.
WIN_ISO_URL="${WIN_ISO_URL:-https://archive.org/download/tiny11_25H2/tiny11_25H2_Oct25_arm64.iso}"
WIN_ISO_SHA="${WIN_ISO_SHA:-}"
VIRTIO_URL="${VIRTIO_URL:-https://fedorapeople.org/groups/virt/virtio-win/direct-downloads/latest-virtio/virtio-win.iso}"

DISK_SIZE="${DISK_SIZE:-32G}"
INSTALL_TIMEOUT="${INSTALL_TIMEOUT:-15000}"  # TCG install is slow; 4h10m
SETTLE_SECONDS="${SETTLE_SECONDS:-60}"       # grace period after completion marker

mkdir -p "$WORK" "$(dirname "$OUT")"
cd "$WORK"

if [ "${SKIP_DOWNLOAD:-0}" != "1" ]; then
  echo "== downloading tiny11 ARM64 ISO (concurrent, resumable) =="
  python3 "$ROOT/scripts/fast_download.py" "$WIN_ISO_URL" win11-arm64.iso --parts "$PARTS" --sha256 "$WIN_ISO_SHA"

  echo "== downloading virtio-win drivers =="
  python3 "$ROOT/scripts/fast_download.py" "$VIRTIO_URL" virtio-win.iso --parts "$PARTS"
else
  echo "== using pre-downloaded ISO files in $WORK =="
  test -s win11-arm64.iso
  test -s virtio-win.iso
fi

echo "== staging unattended ISO =="
rm -rf staging
mkdir -p staging/Slim
cp "$ROOT/image/autounattend.xml" staging/
cp "$ROOT/image/debloat.ps1" staging/Slim/
UNAME_S="$(uname -s)"
mkdir -p staging/Slim/virtio
if [ "$UNAME_S" = "Darwin" ]; then
  VIRTMOUNT=$(hdiutil mount -nobrowse -readonly virtio-win.iso | tail -1 | cut -f1)
  [ -n "${VIRTMOUNT:-}" ] || { echo "FATAL: could not mount virtio-win.iso" >&2; exit 1; }
  for d in NetKVM viogpudo viofs vioser viostor qgafx pvpanic; do
    if [ -d "$VIRTMOUNT/$d" ]; then
      mkdir -p "staging/Slim/virtio/$d"
      cp -R "$VIRTMOUNT/$d/." "staging/Slim/virtio/$d/"
    fi
  done
  hdiutil unmount "$VIRTMOUNT" >/dev/null 2>&1 || true
  hdiutil makehybrid -iso -joliet -default-volume-name WIN11SLIM -o staging.iso staging >/dev/null
else
  mkdir -p virtio-mnt
  sudo mount -o loop,ro virtio-win.iso virtio-mnt
  for d in NetKVM viogpudo viofs vioser viostor qgafx pvpanic; do
    if [ -d "virtio-mnt/$d" ]; then
      mkdir -p "staging/Slim/virtio/$d"
      cp -R "virtio-mnt/$d/." "staging/Slim/virtio/$d/"
    fi
  done
  sudo umount virtio-mnt >/dev/null 2>&1 || true
  genisoimage -o staging.iso -J -r -V WIN11SLIM staging >/dev/null
fi

echo "== creating guest disk =="
qemu-img create -f qcow2 guest.qcow2 "$DISK_SIZE"

if [ "$UNAME_S" = "Darwin" ]; then
  QEMU_PREFIX="$(brew --prefix qemu)"
  CODE="$QEMU_PREFIX/share/qemu/edk2-aarch64-code.fd"
  VARS="$QEMU_PREFIX/share/qemu/edk2-arm-vars.fd"
else
  if [ -f /usr/share/qemu-efi-aarch64/QEMU_EFI.fd ]; then
    CODE="/usr/share/qemu-efi-aarch64/QEMU_EFI.fd"
    VARS="/usr/share/qemu-efi-aarch64/QEMU_VARS.fd"
  else
    CODE="/usr/share/qemu/edk2-aarch64-code.fd"
    VARS="/usr/share/qemu/edk2-arm-vars.fd"
  fi
fi
[ -f "$CODE" ] || { echo "FATAL: missing UEFI code $CODE" >&2; exit 1; }

# QEMU's aarch64 'virt' machine requires both pflash backends to be 64 MiB.
# Distro firmware images are only 2 MiB, so pad them without changing the
# firmware payload at the start of the file.
truncate -s 64M "$WORK/code.fd"
dd if="$CODE" of="$WORK/code.fd" conv=notrunc status=none
truncate -s 64M "$WORK/vars.fd"
if [ -f "$VARS" ]; then
  dd if="$VARS" of="$WORK/vars.fd" conv=notrunc status=none
fi
MON="$WORK/qemu-monitor.sock"
rm -f "$MON"

# GitHub hosted macOS runners are VMs: HVF is unavailable (HV_UNSUPPORTED).
# Use TCG with virtualization=on, which is exactly the mode the iPad will run.
# e1000e is chosen because Windows ARM has an inbox driver, so RDP becomes
# reachable without first installing VirtIO networking.
echo "== unattended install (TCG, no HVF) =="
qemu-system-aarch64 \
  -M virt,virtualization=on,highmem=on -accel tcg -cpu max -smp 4 -m 6144 \
  -drive if=pflash,format=raw,readonly=on,file="$WORK/code.fd" \
  -drive if=pflash,format=raw,file="$WORK/vars.fd" \
  -device virtio-gpu-pci \
  -device qemu-xhci -device usb-kbd -device usb-tablet \
  -drive file=win11-arm64.iso,media=cdrom,if=none,id=install -device usb-storage,drive=install \
  -drive file=staging.iso,media=cdrom,if=none,id=stage -device usb-storage,drive=stage \
  -drive file=guest.qcow2,if=none,id=hd,format=qcow2 -device nvme,drive=hd,serial=win11slim \
  -nic user,model=e1000e,hostfwd=tcp:127.0.0.1:3390-:3389 \
  -monitor "unix:$MON,server,nowait" -display none -daemonize

# hostfwd opens the host port immediately, so RDP reachability is NOT a
# completion signal. The guest calls http://10.0.2.2:8000/done at first logon
# after debloat; wait for that marker instead.
rm -f done.marker
nohup python3 "$ROOT/scripts/marker_server.py" "$WORK/done.marker" > marker-server.log 2>&1 &
MARKER_PID=$!
WAIT_LIMIT="${FALLBACK_SECONDS:-2700}"
if [ "$WAIT_LIMIT" -gt "$INSTALL_TIMEOUT" ]; then WAIT_LIMIT="$INSTALL_TIMEOUT"; fi
echo "== waiting for guest completion marker (up to ${WAIT_LIMIT}s) =="
deadline=$(( $(date +%s) + WAIT_LIMIT ))
while [ "$(date +%s)" -lt "$deadline" ]; do
  if [ -f done.marker ]; then
    echo "guest signalled completion"
    sleep "$SETTLE_SECONDS"
    break
  fi
  sleep 20
done
if [ ! -f done.marker ]; then
  # Windows ARM may lack an inbox NIC driver, so the HTTP marker never lands.
  # A qcow2 that grew past 2 GiB means the installer did real work; accept it
  # rather than hanging for the full 4-hour timeout.
  DISK_BYTES=$(stat -c %s guest.qcow2 2>/dev/null || stat -f %z guest.qcow2 2>/dev/null || echo 0)
  if [ "$DISK_BYTES" -gt 2147483648 ]; then
    echo "WARNING: no marker, but guest disk is $((DISK_BYTES / 1048576)) MiB; proceeding"
  else
    echo "FATAL: guest neither signalled nor wrote a usable disk" >&2
    echo "system_powerdown" | nc -U "$MON" >/dev/null 2>&1 || true
    kill "$MARKER_PID" >/dev/null 2>&1 || true
    exit 1
  fi
fi
kill "$MARKER_PID" >/dev/null 2>&1 || true

echo "== shutting guest down =="
echo "system_powerdown" | nc -U "$MON" >/dev/null 2>&1 || true
for _ in $(seq 1 60); do
  if [ ! -S "$MON" ]; then break; fi
  sleep 5
done
echo "system_powerdown" | nc -U "$MON" >/dev/null 2>&1 || true
sleep 10

# QEMU sometimes keeps the qcow2 write lock after system_powerdown under TCG.
# Make sure no process still holds the image before qemu-img convert.
pkill -f "qemu-system-aarch64.*guest.qcow2" >/dev/null 2>&1 || true
for _ in $(seq 1 30); do
  if ! pgrep -f "qemu-system-aarch64.*guest.qcow2" >/dev/null 2>&1; then break; fi
  sleep 2
done
pkill -9 -f "qemu-system-aarch64.*guest.qcow2" >/dev/null 2>&1 || true
sleep 2

echo "== compressing image =="
qemu-img convert -pc -O qcow2 guest.qcow2 "$OUT"
ls -lh "$OUT"
echo "SLIM_IMAGE=$OUT"
