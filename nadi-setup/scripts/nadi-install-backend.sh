#!/usr/bin/env bash
set -euo pipefail

MODE=""
DISK=""
ESP_PART=""
ROOT_PART=""
TOUCH_EFIVARS=""
NVIDIA_ENABLE=0
NVIDIA_OPEN=1
LOCALE="zh_CN.UTF-8"
PROBE_ESP_DIR=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --mode)
      MODE="${2:-}"
      shift 2
      ;;
    --disk)
      DISK="${2:-}"
      shift 2
      ;;
    --esp-part)
      ESP_PART="${2:-}"
      shift 2
      ;;
    --root-part)
      ROOT_PART="${2:-}"
      shift 2
      ;;
    --touch-efivars)
      TOUCH_EFIVARS="${2:-}"
      shift 2
      ;;
    --nvidia)
      NVIDIA_ENABLE="${2:-0}"
      shift 2
      ;;
    --nvidia-open)
      NVIDIA_OPEN="${2:-1}"
      shift 2
      ;;
    --locale)
      LOCALE="${2:-zh_CN.UTF-8}"
      shift 2
      ;;
    *)
      echo "Unknown option: $1" >&2
      exit 2
      ;;
  esac
done

if [ -z "$MODE" ]; then
  if [ -n "$ESP_PART" ] || [ -n "$ROOT_PART" ]; then
    MODE="partitions"
  else
    MODE="whole-disk"
  fi
fi

if [ "$MODE" != "whole-disk" ] && [ "$MODE" != "partitions" ]; then
  echo "Invalid --mode: $MODE (expected whole-disk or partitions)" >&2
  exit 2
fi

if [ -z "$TOUCH_EFIVARS" ]; then
  if [ "$MODE" = "partitions" ]; then
    TOUCH_EFIVARS="0"
  else
    TOUCH_EFIVARS="1"
  fi
fi

if [ "$TOUCH_EFIVARS" != "0" ] && [ "$TOUCH_EFIVARS" != "1" ]; then
  echo "Invalid --touch-efivars: $TOUCH_EFIVARS (expected 0 or 1)" >&2
  exit 2
fi

emit_progress() {
  echo "PROGRESS:$1:$2"
}

cleanup() {
  if [ -n "${PROBE_ESP_DIR:-}" ] && [ -d "$PROBE_ESP_DIR" ]; then
    umount "$PROBE_ESP_DIR" >/dev/null 2>&1 || true
    rmdir "$PROBE_ESP_DIR" >/dev/null 2>&1 || true
  fi
  if [ -L /var/lib/nadi/sources ]; then
    rm -f /var/lib/nadi/sources
  fi
}
trap cleanup EXIT

if [ "$(id -u)" -ne 0 ]; then
  echo "nadi-install-backend must run as root" >&2
  exit 1
fi

if [ ! -d /sys/firmware/efi ]; then
  echo "UEFI firmware is required to install Nadi OS" >&2
  exit 1
fi

if [ "$MODE" = "whole-disk" ]; then
  if [ -n "$ESP_PART" ] || [ -n "$ROOT_PART" ]; then
    echo "Refusing --esp-part/--root-part when --mode whole-disk is selected" >&2
    exit 1
  fi
  if [ -z "$DISK" ] || [ ! -b "$DISK" ]; then
    echo "Invalid block device: $DISK" >&2
    exit 1
  fi

  DEV_TYPE="$(lsblk -dn -o TYPE "$DISK" 2>/dev/null | head -n1 || true)"
  if [ "$DEV_TYPE" != "disk" ]; then
    echo "Target is not a whole disk device: $DISK ($DEV_TYPE)" >&2
    exit 1
  fi

  if lsblk -nr -o MOUNTPOINT "$DISK" 2>/dev/null | grep -Eq '^/((iso|nix)(/.*)?)?$'; then
    echo "Refusing to overwrite active system/ISO disk: $DISK" >&2
    exit 1
  fi

  if lsblk -nr -o LABEL,FSTYPE "$DISK" 2>/dev/null | grep -Eq 'NADI_OS_LIVE|iso9660'; then
    echo "Refusing to overwrite live installation media disk: $DISK" >&2
    exit 1
  fi
else
  if [ -n "$DISK" ]; then
    echo "Refusing --disk alongside partition mode (--esp-part/--root-part)" >&2
    exit 1
  fi
  if [ -z "$ESP_PART" ] || [ ! -b "$ESP_PART" ] || [ -z "$ROOT_PART" ] || [ ! -b "$ROOT_PART" ]; then
    echo "Both --esp-part and --root-part must be existing block devices" >&2
    exit 1
  fi
  if [ "$(readlink -f "$ESP_PART")" = "$(readlink -f "$ROOT_PART")" ]; then
    echo "EFI partition and Root partition must be distinct devices" >&2
    exit 1
  fi

  for part in "$ESP_PART" "$ROOT_PART"; do
    P_TYPE="$(lsblk -dn -o TYPE "$part" 2>/dev/null | head -n1 || true)"
    if [ "$P_TYPE" != "part" ]; then
      echo "Target is not a partition block device: $part ($P_TYPE)" >&2
      exit 1
    fi
    if [ -n "$(lsblk -nr -o MOUNTPOINT "$part" 2>/dev/null | tr -d '[:space:]')" ]; then
      echo "Refusing to overwrite mounted/active partition: $part" >&2
      exit 1
    fi
    PKNAME="$(lsblk -dn -o PKNAME "$part" 2>/dev/null | head -n1 || true)"
    if [ -n "$PKNAME" ] && [ -b "/dev/$PKNAME" ]; then
      PARENT_DISK="/dev/$PKNAME"
      if lsblk -nr -o MOUNTPOINT "$PARENT_DISK" 2>/dev/null | grep -Eq '^/((iso|nix)(/.*)?)?$'; then
        echo "Refusing partition on active live/system disk: $PARENT_DISK" >&2
        exit 1
      fi
      if lsblk -nr -o LABEL,FSTYPE "$PARENT_DISK" 2>/dev/null | grep -Eq 'NADI_OS_LIVE|iso9660'; then
        echo "Refusing partition on live installation media disk: $PARENT_DISK" >&2
        exit 1
      fi
    fi
  done

  ESP_BYTES="$(lsblk -bdn -o SIZE "$ESP_PART" 2>/dev/null | head -n1 || echo 0)"
  ROOT_BYTES="$(lsblk -bdn -o SIZE "$ROOT_PART" 2>/dev/null | head -n1 || echo 0)"
  if [ "${ESP_BYTES:-0}" -lt 268435456 ] || [ "${ESP_BYTES:-0}" -gt 4294967296 ]; then
    echo "EFI partition size out of range (must be 256 MiB..4 GiB): $ESP_PART ($ESP_BYTES bytes)" >&2
    exit 1
  fi
  if [ "${ROOT_BYTES:-0}" -lt 12884901888 ]; then
    echo "Root partition is too small (must be >= 12 GiB): $ROOT_PART ($ROOT_BYTES bytes)" >&2
    exit 1
  fi

  ESP_FSTYPE="$(blkid -s TYPE -o value "$ESP_PART" 2>/dev/null || true)"
  ESP_LABEL="$(blkid -s LABEL -o value "$ESP_PART" 2>/dev/null || true)"
  if [ "$ESP_FSTYPE" = "vfat" ] && [ "$ESP_LABEL" != "NADIEFI" ]; then
    PROBE_ESP_DIR="$(mktemp -d)"
    if mount -o ro "$ESP_PART" "$PROBE_ESP_DIR" 2>/dev/null; then
      for marker in "EFI/Microsoft" "EFI/GRUB" "EFI/grub" "EFI/arch" "grub" "vmlinuz-linux" "EFI/BOOT/BOOTX64.EFI"; do
        if [ -e "$PROBE_ESP_DIR/$marker" ]; then
          echo "Refusing to format existing OS bootloader ESP ($marker found on $ESP_PART)" >&2
          umount "$PROBE_ESP_DIR" || true
          rmdir "$PROBE_ESP_DIR" || true
          PROBE_ESP_DIR=""
          exit 1
        fi
      done
      umount "$PROBE_ESP_DIR" || true
    fi
    rmdir "$PROBE_ESP_DIR" 2>/dev/null || true
    PROBE_ESP_DIR=""
  fi
fi

SRC_ROOT="/etc/nadi-iso-sources"
for req in nixpkgs m3shapes veyra nadi; do
  if [ ! -d "$SRC_ROOT/$req" ]; then
    echo "Missing offline ISO source tree: $SRC_ROOT/$req" >&2
    exit 1
  fi
done

emit_progress 5 "preparing"
if [ "$MODE" = "whole-disk" ]; then
  while read -r swdev; do
    [ -n "$swdev" ] && swapoff "$swdev" || true
  done < <(lsblk -nr -o PATH,MOUNTPOINT "$DISK" | awk '$2 == "[SWAP]" { print $1 }')
fi
umount -R /mnt 2>/dev/null || true

emit_progress 12 "partitioning"
if [ "$MODE" = "whole-disk" ]; then
  while read -r child; do
    [ -b "$child" ] && wipefs -af "$child" >/dev/null 2>&1 || true
  done < <(lsblk -nr -o PATH,TYPE "$DISK" | awk '$2 == "part" { print $1 }')
  wipefs -af "$DISK" >/dev/null 2>&1 || true
  parted -s "$DISK" \
    mklabel gpt \
    mkpart ESP fat32 1MiB 1025MiB \
    set 1 esp on \
    mkpart NADI_ROOT btrfs 1025MiB 100%

  case "$DISK" in
    *[0-9])
      PART_ESP="${DISK}p1"
      PART_ROOT="${DISK}p2"
      ;;
    *)
      PART_ESP="${DISK}1"
      PART_ROOT="${DISK}2"
      ;;
  esac

  partprobe "$DISK" || true
  udevadm settle || true

  for _ in $(seq 1 25); do
    if [ -b "$PART_ESP" ] && [ -b "$PART_ROOT" ]; then
      break
    fi
    sleep 0.2
  done

  if [ ! -b "$PART_ESP" ] || [ ! -b "$PART_ROOT" ]; then
    echo "Partition nodes did not appear for $DISK" >&2
    exit 1
  fi
else
  PART_ESP="$ESP_PART"
  PART_ROOT="$ROOT_PART"
  wipefs -af "$PART_ESP" >/dev/null 2>&1 || true
  wipefs -af "$PART_ROOT" >/dev/null 2>&1 || true
  udevadm settle || true
fi

emit_progress 22 "formatting"
mkfs.fat -F 32 -n NADIEFI "$PART_ESP"
mkfs.btrfs -f -L NADI_ROOT "$PART_ROOT"

emit_progress 32 "subvolumes"
mount "$PART_ROOT" /mnt
btrfs subvolume create /mnt/@
btrfs subvolume create /mnt/@home
btrfs subvolume create /mnt/@nix
btrfs subvolume create /mnt/@log
umount /mnt

mount -o subvol=@,compress=zstd,noatime "$PART_ROOT" /mnt
mkdir -p /mnt/boot /mnt/home /mnt/nix /mnt/var/log /mnt/var/lib/nadi /mnt/etc/nadi
mount -o subvol=@home,compress=zstd,noatime "$PART_ROOT" /mnt/home
mount -o subvol=@nix,compress=zstd,noatime "$PART_ROOT" /mnt/nix
mount -o subvol=@log,compress=zstd,noatime "$PART_ROOT" /mnt/var/log
mount -o umask=0077 "$PART_ESP" /mnt/boot

emit_progress 42 "generating_config"
ESP_UUID="$(blkid -s UUID -o value "$PART_ESP")"
ROOT_UUID="$(blkid -s UUID -o value "$PART_ROOT")"

if [ -z "$ESP_UUID" ] || [ -z "$ROOT_UUID" ]; then
  echo "Failed to resolve partition UUIDs" >&2
  exit 1
fi

cat > /mnt/etc/nadi/filesystems.nix <<EOF
{ ... }:

{
  fileSystems."/" = {
    device = "/dev/disk/by-uuid/${ROOT_UUID}";
    fsType = "btrfs";
    options = [ "subvol=@" "compress=zstd" "noatime" ];
  };

  fileSystems."/home" = {
    device = "/dev/disk/by-uuid/${ROOT_UUID}";
    fsType = "btrfs";
    options = [ "subvol=@home" "compress=zstd" "noatime" ];
  };

  fileSystems."/nix" = {
    device = "/dev/disk/by-uuid/${ROOT_UUID}";
    fsType = "btrfs";
    options = [ "subvol=@nix" "compress=zstd" "noatime" ];
  };

  fileSystems."/var/log" = {
    device = "/dev/disk/by-uuid/${ROOT_UUID}";
    fsType = "btrfs";
    options = [ "subvol=@log" "compress=zstd" "noatime" ];
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/${ESP_UUID}";
    fsType = "vfat";
    options = [ "fmask=0077" "dmask=0077" ];
  };
EOF

if [ "$TOUCH_EFIVARS" = "0" ]; then
  cat >> /mnt/etc/nadi/filesystems.nix <<'EOF'

  boot.loader.efi.canTouchEfiVariables = false;
EOF
fi
echo "}" >> /mnt/etc/nadi/filesystems.nix

nixos-generate-config --no-filesystems --root /mnt --show-hardware-config > /mnt/etc/nadi/hardware-configuration.nix

emit_progress 52 "copying_sources"
mkdir -p /mnt/var/lib/nadi/sources
for src in nixpkgs m3shapes veyra nadi; do
  rm -rf "/mnt/var/lib/nadi/sources/$src"
  mkdir -p "/mnt/var/lib/nadi/sources/$src"
  cp -a "$SRC_ROOT/$src/." "/mnt/var/lib/nadi/sources/$src/"
done
chmod -R u+rwX,go+rX /mnt/var/lib/nadi/sources

cp /mnt/var/lib/nadi/sources/nadi/profiles/nadi-installed-base.nix /mnt/etc/nadi/installed-base.nix
chmod 0644 /mnt/etc/nadi/installed-base.nix

cat > /mnt/etc/nadi/flake.nix <<'EOF'
# nadi-ota-managed: true
{
  description = "Nadi OS — Declarative Installed System Configuration";

  inputs = {
    nixpkgs.url = "path:/var/lib/nadi/sources/nixpkgs";
    m3shapes = {
      url = "path:/var/lib/nadi/sources/m3shapes";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    veyra = {
      url = "path:/var/lib/nadi/sources/veyra";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.m3shapes.follows = "m3shapes";
    };
    nadi = {
      url = "path:/var/lib/nadi/sources/nadi";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.veyra.follows = "veyra";
    };
  };

  outputs = { nixpkgs, nadi, ... }: {
    nixosConfigurations.nadi = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        nadi.nixosModules.nadi-os
        ./hardware-configuration.nix
        ./filesystems.nix
        ./installed-base.nix
        ./custom.nix
        {
          nadi.managedStateFile = ./state.json;
        }
      ];
    };
  };
}
EOF

if [ "$NVIDIA_ENABLE" = "1" ]; then
  NV_EN=true
else
  NV_EN=false
fi
if [ "$NVIDIA_OPEN" = "1" ]; then
  NV_OP=true
else
  NV_OP=false
fi

cat > /mnt/etc/nadi/state.json <<EOF
{
  "schema_version": 1,
  "hostName": "nadi",
  "locale": "${LOCALE}",
  "nvidiaEnable": ${NV_EN},
  "nvidiaOpen": ${NV_OP},
  "flatpakEnable": true,
  "linyapsEnable": true,
  "xwaylandEnable": false,
  "greeterMode": "session-lock",
  "defaultUser": null,
  "otaChannel": "stable",
  "extraPackages": []
}
EOF

if [ -f /mnt/var/lib/nadi/sources/nadi/profiles/custom-template.nix ]; then
  cp /mnt/var/lib/nadi/sources/nadi/profiles/custom-template.nix /mnt/etc/nadi/custom.nix
else
  cat > /mnt/etc/nadi/custom.nix <<'EOF'
{ config, lib, pkgs, ... }:

{
  # Add local hardware overrides or explicit system options here.
  environment.systemPackages = with pkgs; [
  ];
}
EOF
fi

chmod 0644 /mnt/etc/nadi/flake.nix /mnt/etc/nadi/state.json /mnt/etc/nadi/custom.nix /mnt/etc/nadi/filesystems.nix /mnt/etc/nadi/hardware-configuration.nix

mkdir -p /var/lib/nadi /mnt/tmp
chmod 1777 /mnt/tmp
export TMPDIR=/mnt/tmp
ln -sfn /mnt/var/lib/nadi/sources /var/lib/nadi/sources

nix --extra-experimental-features "nix-command flakes" flake lock --offline /mnt/etc/nadi

emit_progress 65 "installing_system"
SYSTEM_PATH="$(nix --extra-experimental-features "nix-command flakes" build \
  --offline \
  --no-link \
  --print-out-paths \
  --no-write-lock-file \
  "/mnt/etc/nadi#nixosConfigurations.nadi.config.system.build.toplevel")"

emit_progress 80 "copying_offline_closure"
nix --extra-experimental-features nix-command copy --no-check-sigs --to /mnt "$SYSTEM_PATH"

nixos-install \
  --root /mnt \
  --no-root-passwd \
  --no-channel-copy \
  --option substituters "" \
  --system "$SYSTEM_PATH"

emit_progress 90 "copying_offline_closure"
if [ -f /etc/nadi-iso-offline-paths ]; then
  mapfile -t EXTRA_PATHS < /etc/nadi-iso-offline-paths
  if [ "${#EXTRA_PATHS[@]}" -gt 0 ]; then
    nix --extra-experimental-features nix-command copy --no-check-sigs --to /mnt "${EXTRA_PATHS[@]}"
  fi
fi

emit_progress 95 "finalizing"
OOBE_LANG="en_US"
if [[ "${LOCALE,,}" == zh* ]]; then
  OOBE_LANG="zh_CN"
fi
cat > /mnt/var/lib/nadi/oobe-pending <<EOF
{"language":"${OOBE_LANG}"}
EOF
chmod 0644 /mnt/var/lib/nadi/oobe-pending

rm -rf /mnt/tmp/* /mnt/tmp/.[!.]* 2>/dev/null || true
sync
umount -R /mnt
echo "GRUB_CHAINLOAD_UUID:${ESP_UUID}"
if [ "$TOUCH_EFIVARS" = "0" ]; then
  cat <<EOF
Arch GRUB /etc/grub.d/40_custom snippet:
menuentry "Nadi OS (systemd-boot)" --class os {
    insmod part_gpt
    insmod fat
    search --no-floppy --fs-uuid --set=root ${ESP_UUID}
    chainloader /EFI/systemd/systemd-bootx64.efi
}
EOF
fi
emit_progress 100 "done"
