#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SIM_DIR="${NADI_SIM_DIR:-/tmp/nadi-baremetal-sim}"
MODE="install"
RESET_STATE=0
ISO_PATH=""

usage() {
  cat <<EOF
Usage: $(basename "$0") [--mode install|boot] [--reset] [--iso <path>]

Simulates a UEFI bare-metal PC in KVM:
  - Q35 + OVMF UEFI (persistent NVRAM) + -cpu host
  - 40 GiB PCIe NVMe SSD (${SIM_DIR}/nvme.qcow2)
  - USB 3.0 xHCI boot stick (in --mode install)
  - Intel e1000e NIC (user-mode NAT) + Intel HDA audio + OpenGL virtio-vga-gl
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --mode)
      MODE="${2:-install}"
      shift 2
      ;;
    --reset)
      RESET_STATE=1
      shift
      ;;
    --iso)
      ISO_PATH="${2:-}"
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [ "$MODE" != "install" ] && [ "$MODE" != "boot" ]; then
  echo "Invalid --mode: $MODE (expected install or boot)" >&2
  exit 2
fi

mkdir -p "$SIM_DIR"
NVME_IMG="$SIM_DIR/nvme.qcow2"
OVMF_VARS="$SIM_DIR/OVMF_VARS.fd"

OVMF_DIR="$(nix --extra-experimental-features "nix-command flakes" build --no-link --print-out-paths \
  "path:/nix/store/59pnz1gpkii5dk7yqicznp9b4rxcnp63-source#OVMF.fd" 2>/dev/null || true)"
if [ -z "$OVMF_DIR" ] || [ ! -f "$OVMF_DIR/FV/OVMF_CODE.fd" ]; then
  OVMF_DIR="$(nix --extra-experimental-features "nix-command flakes" build --no-link --print-out-paths \
    "$ROOT_DIR#nixosConfigurations.nadi-iso.pkgs.OVMF.fd")"
fi
OVMF_CODE="$OVMF_DIR/FV/OVMF_CODE.fd"
OVMF_VARS_SRC="$OVMF_DIR/FV/OVMF_VARS.fd"

if [ "$RESET_STATE" = "1" ] || [ ! -f "$NVME_IMG" ]; then
  rm -f "$NVME_IMG"
  qemu-img create -f qcow2 "$NVME_IMG" 40G
fi

if [ "$RESET_STATE" = "1" ] || [ ! -f "$OVMF_VARS" ]; then
  cp -f "$OVMF_VARS_SRC" "$OVMF_VARS"
  chmod u+rw "$OVMF_VARS"
fi

if [ "$MODE" = "install" ]; then
  if [ -z "$ISO_PATH" ]; then
    if compgen -G "$ROOT_DIR/result/iso/*.iso" >/dev/null; then
      ISO_PATH="$(compgen -G "$ROOT_DIR/result/iso/*.iso" | head -n1)"
    else
      ISO_OUT="$(nix --extra-experimental-features "nix-command flakes" build --no-link --print-out-paths "$ROOT_DIR#iso")"
      ISO_PATH="$(find "$ISO_OUT/iso" -maxdepth 1 -name '*.iso' | head -n1)"
    fi
  fi
  if [ -z "$ISO_PATH" ] || [ ! -f "$ISO_PATH" ]; then
    echo "Live ISO not found: $ISO_PATH" >&2
    exit 1
  fi
fi

QEMU_ARGS=(
  -machine q35,accel=kvm
  -cpu host
  -m 6144
  -smp 4
  -device virtio-rng-pci
  -vga none
  -device virtio-vga-gl,xres=1600,yres=900
  -display sdl,gl=on
  -device intel-hda
  -device hda-duplex
  -netdev user,id=net0
  -device e1000e,netdev=net0
  -device qemu-xhci,id=xhci
  -device usb-tablet
  -device usb-kbd
  -drive "if=pflash,format=raw,readonly=on,file=$OVMF_CODE"
  -drive "if=pflash,format=raw,file=$OVMF_VARS"
  -drive "id=nvme0,if=none,format=qcow2,file=$NVME_IMG"
  -device nvme,drive=nvme0,serial=NADINVME0
)

if [ "$MODE" = "install" ]; then
  QEMU_ARGS+=(
    -drive "id=usbiso,if=none,format=raw,readonly=on,file=$ISO_PATH"
    -device "usb-storage,bus=xhci.0,drive=usbiso,removable=on"
  )
fi

echo "Launching Nadi OS bare-metal simulation VM ($MODE)..."
echo "  State dir: $SIM_DIR"
[ -n "$ISO_PATH" ] && echo "  USB ISO:   $ISO_PATH"
exec qemu-system-x86_64 "${QEMU_ARGS[@]}"
