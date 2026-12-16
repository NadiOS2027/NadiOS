#!/usr/bin/env bash
set -euo pipefail

# Nadi OS M4 Hardware & Desktop Matrix Evidence Collector
# Read-only diagnostics helper: emits a Markdown block summarizing real hardware,
# DRM/KMS handoff telemetry, Prism per-output policy, PipeWire ScreenCast readiness,
# fcitx5 IME status, power services, and crash/coredump counts.

echo "## Nadi OS Hardware Validation Report ($(date -Iseconds))"
echo ""
echo "### 1. System & Kernel"
echo '```text'
grep -E '^(NAME|ID|ID_LIKE|VERSION_ID)=' /etc/os-release 2>/dev/null || cat /etc/os-release
uname -a
echo '```'
echo ""

echo "### 2. GPUs & DRM Connectors"
echo '```text'
if command -v lspci >/dev/null 2>&1; then
  lspci -nn | grep -iE 'vga|3d|display' || true
else
  echo "lspci not found"
fi
for status_file in /sys/class/drm/card*-*/status; do
  [ -e "$status_file" ] || continue
  conn_dir="$(dirname "$status_file")"
  status="$(cat "$status_file" 2>/dev/null || echo unknown)"
  modes_head="$(head -n 3 "$conn_dir/modes" 2>/dev/null | tr '\n' ' ' || true)"
  echo "$(basename "$conn_dir"): status=${status} modes=[${modes_head% }]"
done
echo '```'
echo ""

echo "### 3. Live Compositor IPC & Prism State"
echo '```json'
RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
IPC_SOCK="${VEYRA_IPC_SOCKET:-$(ls -1 "$RUNTIME_DIR"/veyra-ipc-*.sock 2>/dev/null | head -n1 || true)}"
if [ -n "$IPC_SOCK" ] && [ -S "$IPC_SOCK" ] && command -v python3 >/dev/null 2>&1; then
  python3 - "$IPC_SOCK" <<'PY'
import json, socket, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(3)
s.connect(sys.argv[1])
snap = json.loads(s.makefile().readline())
print(json.dumps({
    "locked": snap.get("locked"),
    "greeter_mode": snap.get("greeter_mode"),
    "active_output": snap.get("output"),
    "outputs": snap.get("outputs"),
    "window_count": len(snap.get("windows", [])),
}, indent=2))
PY
else
  echo '{"error":"no active veyra-ipc socket"}'
fi
echo '```'
echo ""

echo "### 4. Compositor DRM Capabilities & Veyra-Greeter KMS Handoff Telemetry"
echo '```text'
journalctl -t veyra-greeter-compositor -b --no-pager 2>/dev/null \
  | grep -E 'Standalone DRM/KMS|Veyra DRM greeter handoff completed|Initialized standalone DRM output' \
  | tail -n 10 || true
journalctl --user -b --no-pager 2>/dev/null \
  | grep -E 'Standalone DRM/KMS|Veyra DRM handoff receiver|Initialized standalone DRM output|Veyra standalone DRM compositor' \
  | tail -n 15 || true
echo '```'
echo ""

echo "### 5. PipeWire ScreenCast, IME & Power"
echo '```text'
systemctl --user is-active pipewire.service wireplumber.service 2>/dev/null || true
PORTAL_BIN="$(command -v xdg-desktop-portal-veyra 2>/dev/null || true)"
HELPER_BIN=""
if [ -n "$PORTAL_BIN" ]; then
  HELPER_BIN="$(grep -oE '/nix/store/[^ "'\'']+/veyra-screencast-helper|/[^ "'\'']+/veyra-screencast-helper' "$(readlink -f "$PORTAL_BIN")" 2>/dev/null | head -n1 || true)"
  if [ -z "$HELPER_BIN" ]; then
    HELPER_DIR="$(grep -oE '/nix/store/[^ "'\'']+veyra-portal[^ "'\'']*' "$PORTAL_BIN" 2>/dev/null | head -n1 || true)"
    [ -n "$HELPER_DIR" ] && HELPER_BIN="${HELPER_DIR}/veyra-screencast-helper"
  fi
fi
for cand in "$HELPER_BIN" /usr/lib/veyra-portal/veyra-screencast-helper /run/current-system/sw/lib/veyra-portal/veyra-screencast-helper; do
  if [ -n "$cand" ] && [ -x "$cand" ]; then
    echo "veyra-screencast-helper --check-caps ($cand):"
    "$cand" --check-caps || true
    break
  fi
done
if command -v fcitx5-remote >/dev/null 2>&1; then
  echo -n "fcitx5-remote: "
  fcitx5-remote 2>&1 || true
fi
if command -v powerprofilesctl >/dev/null 2>&1; then
  echo "power-profile: $(powerprofilesctl get 2>/dev/null || echo unavailable)"
fi
echo "quickshell crashes: $(ls -A "${HOME}/.cache/quickshell/crashes" 2>/dev/null | wc -l)"
echo "systemd-coredump entries this boot: $(journalctl _COMM=systemd-coredump -b --no-pager -q 2>/dev/null | wc -l)"
echo '```'
