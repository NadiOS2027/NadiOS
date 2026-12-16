#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"

GPU_MODE="igpu"
DISPLAY_MODE="sdl"
RENDER_NODE="${RENDER_NODE:-/dev/dri/renderD128}"
RES="1600x900"
DISK="${NIX_DISK_IMAGE:-/tmp/nadi-vm.qcow2}"
MEM="4096"
CPUS="4"
VM_OUT=""
EXTRA_QEMU_ARGS=()

usage() {
  cat <<'EOF'
Usage: run-vm-gpu.sh [OPTIONS] [-- EXTRA_QEMU_ARGS...]

Launch Nadi OS (nadi-vm) using host QEMU 11 + VirGL 3D acceleration.

Options:
  --gpu <igpu|host>        Target GPU backend for VirGL (default: igpu -> /dev/dri/renderD128)
  --display <sdl|gtk|headless>
                           Host QEMU display backend (default: sdl)
  --render-node <path>     DRM render node for igpu/headless (default: /dev/dri/renderD128)
  --res <WxH>              Virtual display resolution (default: 1600x900)
  --disk <path>            QCOW2 VM disk path (default: $NIX_DISK_IMAGE or /tmp/nadi-vm.qcow2)
  --mem <MB>               VM memory in MiB (default: 4096)
  --cpus <N>               VM vCPU count (default: 4)
  --vm-out <nix-store-dir> Pre-built nixos-vm output directory (skips `nix build`)
  --extra-qemu-arg <arg>   Pass an extra argument directly to qemu-system-x86_64 (repeatable)
  -h, --help               Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --gpu)
      GPU_MODE="$2"; shift 2 ;;
    --display)
      DISPLAY_MODE="$2"; shift 2 ;;
    --render-node)
      RENDER_NODE="$2"; shift 2 ;;
    --res)
      RES="$2"; shift 2 ;;
    --disk)
      DISK="$2"; shift 2 ;;
    --mem)
      MEM="$2"; shift 2 ;;
    --cpus)
      CPUS="$2"; shift 2 ;;
    --vm-out)
      VM_OUT="$2"; shift 2 ;;
    --extra-qemu-arg)
      EXTRA_QEMU_ARGS+=("$2"); shift 2 ;;
    --)
      shift
      EXTRA_QEMU_ARGS+=("$@")
      break ;;
    -h|--help)
      usage; exit 0 ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2 ;;
  esac
done

case "$GPU_MODE" in
  igpu|host) ;;
  *) echo "Invalid --gpu mode: $GPU_MODE (expected igpu or host)" >&2; exit 2 ;;
esac

case "$DISPLAY_MODE" in
  sdl|gtk|headless) ;;
  *) echo "Invalid --display mode: $DISPLAY_MODE (expected sdl, gtk, or headless)" >&2; exit 2 ;;
esac

if [[ ! "$RES" =~ ^([0-9]+)x([0-9]+)$ ]]; then
  echo "Invalid --res format: $RES (expected WxH, e.g. 1600x900)" >&2
  exit 2
fi
XRES="${BASH_REMATCH[1]}"
YRES="${BASH_REMATCH[2]}"

QEMU_BIN="${QEMU_BIN:-/usr/bin/qemu-system-x86_64}"
QEMU_IMG_BIN="${QEMU_IMG_BIN:-/usr/bin/qemu-img}"
VIRTIOFSD_BIN="${VIRTIOFSD_BIN:-/usr/lib/virtiofsd}"

for bin in "$QEMU_BIN" "$QEMU_IMG_BIN" "$VIRTIOFSD_BIN"; do
  if [[ ! -x "$bin" ]]; then
    echo "Required host binary not executable: $bin" >&2
    exit 1
  fi
done

if [[ -z "$VM_OUT" ]]; then
  echo "Resolving nadi-vm store path..."
  VM_OUT="$(cd "$REPO_ROOT" && nix build .#nixosConfigurations.nadi-vm.config.system.build.vm --no-link --print-out-paths)"
fi

RUNNER="${VM_OUT}/bin/run-nadi-vm-vm"
if [[ ! -f "$RUNNER" ]]; then
  echo "VM runner script not found: $RUNNER" >&2
  exit 1
fi

TOPLEVEL="$(grep -oE '/nix/store/[^ }"]+-nixos-system-nadi-vm[^/"}"]*' "$RUNNER" | head -n1)"
KERNEL="${TOPLEVEL}/kernel"
INITRD="$(grep -oE '/nix/store/[^ }"]+-initrd-linux-[^ }"]+/initrd' "$RUNNER" | head -n1)"
REGINFO="$(grep -oE 'regInfo=[^ ]+' "$RUNNER" | head -n1 | cut -d= -f2)"

for p in "$TOPLEVEL" "$KERNEL" "$INITRD"; do
  if [[ ! -e "$p" ]]; then
    echo "Failed to resolve VM artifact from $RUNNER: $p" >&2
    exit 1
  fi
done

if [[ -z "$REGINFO" ]]; then
  echo "Failed to extract regInfo from $RUNNER" >&2
  exit 1
fi

if [[ ! -e "$DISK" ]]; then
  echo "Creating QCOW2 disk image at $DISK (8192M)..."
  mkdir -p "$(dirname -- "$DISK")"
  raw_tmp="$(mktemp /tmp/nadi-disk-XXXXXX.raw)"
  "$QEMU_IMG_BIN" create -f raw "$raw_tmp" 8192M
  mkfs.ext4 -q -L nixos "$raw_tmp"
  "$QEMU_IMG_BIN" convert -f raw -O qcow2 "$raw_tmp" "$DISK"
  rm -f "$raw_tmp"
fi

TMPDIR_VM="$(mktemp -d /tmp/nadi-vm-gpu.XXXXXXXXXX)"
SHARED_DIR="${SHARED_DIR:-$TMPDIR_VM/xchg}"
mkdir -p "$TMPDIR_VM/xchg" "$TMPDIR_VM/socks"

VIRTIOFS_PIDS=()
QEMU_PID=""
cleanup() {
  if [[ -n "$QEMU_PID" ]]; then
    kill "$QEMU_PID" 2>/dev/null || true
    wait "$QEMU_PID" 2>/dev/null || true
  fi
  for pid in "${VIRTIOFS_PIDS[@]:-}"; do
    kill "$pid" 2>/dev/null || true
  done
  wait 2>/dev/null || true
  rm -rf "$TMPDIR_VM"
}
trap cleanup EXIT INT TERM

start_virtiofsd() {
  local name="$1"
  local shared_dir="$2"
  local cache_mode="$3"
  local readonly_flag="$4"
  local sock="$TMPDIR_VM/socks/${name}"
  local args=(
    "--shared-dir" "$shared_dir"
    "--socket-path" "$sock"
    "--cache" "$cache_mode"
    "--sandbox" "namespace"
  )
  if [[ "$readonly_flag" == "ro" ]]; then
    args+=("--readonly")
  fi
  "$VIRTIOFSD_BIN" "${args[@]}" >/dev/null 2>"$TMPDIR_VM/virtiofsd-${name}.log" &
  VIRTIOFS_PIDS+=("$!")

  local i=0
  while [[ ! -S "$sock" ]]; do
    sleep 0.05
    i=$((i + 1))
    if [[ $i -ge 100 ]]; then
      echo "virtiofsd (${name}) failed to create socket $sock:" >&2
      cat "$TMPDIR_VM/virtiofsd-${name}.log" >&2 || true
      exit 1
    fi
  done
}

start_virtiofsd "nix-store" "/nix/store" "always" "ro"
start_virtiofsd "shared" "$SHARED_DIR" "auto" "rw"
start_virtiofsd "xchg" "$TMPDIR_VM/xchg" "auto" "rw"

DISPLAY_ARGS=()
if [[ "$GPU_MODE" == "igpu" ]]; then
  if [[ ! -e "$RENDER_NODE" ]]; then
    echo "Requested render node not found: $RENDER_NODE" >&2
    exit 1
  fi
  if [[ "$DISPLAY_MODE" != "headless" ]]; then
    export __EGL_VENDOR_LIBRARY_FILENAMES="/usr/share/glvnd/egl_vendor.d/50_mesa.json"
    export DRI_PRIME="${DRI_PRIME:-pci-0000_00_02_0}"
  fi
fi

case "$DISPLAY_MODE" in
  sdl)
    DISPLAY_ARGS=("-display" "sdl,gl=on")
    ;;
  gtk)
    DISPLAY_ARGS=("-display" "gtk,gl=on")
    ;;
  headless)
    DISPLAY_ARGS=("-display" "egl-headless,rendernode=${RENDER_NODE}" "-serial" "stdio")
    ;;
esac

KERNEL_APPEND="$(cat "${TOPLEVEL}/kernel-params") init=${TOPLEVEL}/init regInfo=${REGINFO} console=ttyS0,115200n8 console=tty0 ${QEMU_KERNEL_PARAMS:-}"

echo "Starting Nadi OS VM (gpu=${GPU_MODE}, display=${DISPLAY_MODE}, res=${RES}, mem=${MEM}M, cpus=${CPUS})..."

"$QEMU_BIN" \
  -machine q35,accel=kvm:tcg \
  -cpu host \
  -name nadi-vm \
  -m "$MEM" \
  -smp "$CPUS" \
  -device virtio-rng-pci \
  -net nic,netdev=user.0,model=virtio \
  -netdev user,id=user.0 \
  -drive "cache=writeback,file=${DISK},id=drive1,if=none,index=1,werror=report" \
  -device virtio-blk-pci,bootindex=1,drive=drive1,serial=root \
  -vga none \
  -device "virtio-vga-gl,xres=${XRES},yres=${YRES}" \
  "${DISPLAY_ARGS[@]}" \
  -device virtio-keyboard \
  -usb \
  -device usb-tablet,bus=usb-bus.0 \
  -object "memory-backend-memfd,id=mem0,size=${MEM}M,share=on" \
  -machine memory-backend=mem0 \
  -chardev "socket,id=nix-store,path=${TMPDIR_VM}/socks/nix-store" \
  -device vhost-user-fs-pci,chardev=nix-store,tag=nix-store \
  -chardev "socket,id=shared,path=${TMPDIR_VM}/socks/shared" \
  -device vhost-user-fs-pci,chardev=shared,tag=shared \
  -chardev "socket,id=xchg,path=${TMPDIR_VM}/socks/xchg" \
  -device vhost-user-fs-pci,chardev=xchg,tag=xchg \
  -kernel "$KERNEL" \
  -initrd "$INITRD" \
  -append "$KERNEL_APPEND" \
  "${EXTRA_QEMU_ARGS[@]}" &
QEMU_PID="$!"
wait "$QEMU_PID"
rc=$?
QEMU_PID=""
exit "$rc"
