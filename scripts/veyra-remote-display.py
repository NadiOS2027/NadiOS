#!/usr/bin/env python3
"""Dynamic virtual display CLI for Nadi OS (Veyra compositor)."""

import argparse
import glob
import json
import os
import socket
import sys
import time
from typing import Any, Dict, Optional, Tuple


DEFAULT_OUTPUT_NAME = "VIRTUAL-1"


def parse_bool(raw: str) -> bool:
    val = raw.strip().lower()
    if val in ("1", "true", "yes", "on"):
        return True
    if val in ("0", "false", "no", "off"):
        return False
    raise argparse.ArgumentTypeError(f"expected boolean (true/false), got {raw!r}")


def parse_positive_int(raw: Optional[str], fallback: int) -> int:
    if raw is None or not str(raw).strip():
        return fallback
    try:
        return int(float(str(raw).strip()))
    except ValueError:
        return fallback


def parse_positive_float(raw: Optional[str], fallback: float) -> float:
    if raw is None or not str(raw).strip():
        return fallback
    try:
        return float(str(raw).strip())
    except ValueError:
        return fallback


def recommend_scale(width: int, height: int) -> float:
    max_edge = max(width, height)
    if max_edge >= 2800:
        return 2.0
    if max_edge >= 2200:
        return 1.5
    return 1.0


def find_ipc_socket() -> str:
    explicit = os.environ.get("VEYRA_IPC_SOCKET", "").strip()
    if explicit and os.path.exists(explicit):
        return explicit

    runtime_dir = os.environ.get("XDG_RUNTIME_DIR", "").strip()
    if not runtime_dir:
        runtime_dir = f"/run/user/{os.getuid()}"

    candidates = glob.glob(os.path.join(runtime_dir, "veyra-ipc-*.sock"))
    candidates.sort(key=lambda p: os.path.getmtime(p), reverse=True)
    for cand in candidates:
        if os.path.exists(cand):
            return cand

    raise RuntimeError(
        f"Could not locate Veyra IPC socket (checked VEYRA_IPC_SOCKET and {runtime_dir}/veyra-ipc-*.sock)"
    )


def send_ipc(sock_path: str, payload: Dict[str, Any]) -> Tuple[Dict[str, Any], Optional[Dict[str, Any]]]:
    wire = json.dumps(payload, separators=(",", ":")) + "\n"
    state_obj: Optional[Dict[str, Any]] = None
    with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
        sock.settimeout(2.0)
        sock.connect(sock_path)
        sock.sendall(wire.encode("utf-8"))
        reader = sock.makefile("r", encoding="utf-8", errors="replace")
        for line in reader:
            text = line.strip()
            if not text:
                continue
            try:
                msg = json.loads(text)
            except json.JSONDecodeError:
                continue
            msg_type = msg.get("type")
            if msg_type == "state":
                state_obj = msg
            elif msg_type == "reply":
                return msg, state_obj
    raise RuntimeError(f"Compositor IPC closed before returning reply for {payload.get('cmd')!r}")


def wait_for_virtual_output(sock_path: str, name: str, timeout_s: float = 2.0) -> bool:
    deadline = time.monotonic() + timeout_s
    while time.monotonic() < deadline:
        reply, snap = send_ipc(sock_path, {"version": 1, "cmd": "get_state"})
        if reply.get("ok") and snap is not None:
            for out in snap.get("outputs", []):
                if out.get("name") == name and out.get("enabled") is True:
                    return True
        time.sleep(0.05)
    return False


def cmd_start(args: argparse.Namespace) -> int:
    width = parse_positive_int(
        str(args.width) if args.width is not None else os.environ.get("VEYRA_VIRTUAL_WIDTH"),
        1920,
    )
    height = parse_positive_int(
        str(args.height) if args.height is not None else os.environ.get("VEYRA_VIRTUAL_HEIGHT"),
        1080,
    )
    fps = parse_positive_float(
        str(args.fps) if args.fps is not None else os.environ.get("VEYRA_VIRTUAL_FPS"),
        60.0,
    )

    width = max(320, min(7680, width))
    height = max(240, min(4320, height))
    fps = max(24.0, min(240.0, fps))
    refresh_mhz = int(round(fps * 1000.0))
    scale = (
        max(0.5, min(4.0, float(args.scale)))
        if args.scale is not None
        else recommend_scale(width, height)
    )
    exclusive = not args.extend

    sock_path = find_ipc_socket()

    try:
        send_ipc(sock_path, {"version": 1, "cmd": "destroy_virtual_output", "name": args.name})
    except Exception:
        pass

    reply, _ = send_ipc(
        sock_path,
        {
            "version": 1,
            "cmd": "create_virtual_output",
            "name": args.name,
            "width": width,
            "height": height,
            "refresh_mhz": refresh_mhz,
            "scale": scale,
            "exclusive": exclusive,
        },
    )
    if not reply.get("ok"):
        print(f"create_virtual_output failed: {reply.get('error', 'unknown_error')}", file=sys.stderr)
        return 1

    assigned_name = str(reply.get("name") or args.name)
    ready = wait_for_virtual_output(sock_path, assigned_name, timeout_s=2.0)
    print(
        json.dumps(
            {
                "ok": True,
                "name": assigned_name,
                "width": width,
                "height": height,
                "refresh_mhz": refresh_mhz,
                "scale": scale,
                "exclusive": exclusive,
                "ready": ready,
            }
        )
    )
    return 0


def cmd_stop(args: argparse.Namespace) -> int:
    try:
        sock_path = find_ipc_socket()
    except RuntimeError as exc:
        print(f"warning: {exc}", file=sys.stderr)
        return 0

    reply, _ = send_ipc(
        sock_path,
        {"version": 1, "cmd": "destroy_virtual_output", "name": args.name},
    )
    if not reply.get("ok") and reply.get("error") != "virtual_output_not_found":
        print(f"destroy_virtual_output failed: {reply.get('error', 'unknown_error')}", file=sys.stderr)
        return 1
    print(json.dumps({"ok": True, "name": args.name}))
    return 0


def cmd_status(_args: argparse.Namespace) -> int:
    sock_path = find_ipc_socket()
    reply, snap = send_ipc(sock_path, {"version": 1, "cmd": "get_state"})
    if not reply.get("ok") or snap is None:
        print("failed to fetch compositor state", file=sys.stderr)
        return 1
    virtual_outputs = [out for out in snap.get("outputs", []) if out.get("virtual") is True]
    print(
        json.dumps(
            {
                "remote_physical_dpms_off": snap.get("remote_physical_dpms_off", False),
                "allow_remote_lock_screen": snap.get("allow_remote_lock_screen", True),
                "active_output": snap.get("output"),
                "virtual_outputs": virtual_outputs,
            },
            indent=2,
        )
    )
    return 0


def cmd_config(args: argparse.Namespace) -> int:
    if args.physical_dpms_off is None and args.allow_lock_screen is None:
        print("must specify --physical-dpms-off and/or --allow-lock-screen", file=sys.stderr)
        return 2
    sock_path = find_ipc_socket()
    payload: Dict[str, Any] = {"version": 1, "cmd": "set_remote_config"}
    if args.physical_dpms_off is not None:
        payload["physical_dpms_off"] = args.physical_dpms_off
    if args.allow_lock_screen is not None:
        payload["allow_lock_screen"] = args.allow_lock_screen
    reply, _ = send_ipc(sock_path, payload)
    if not reply.get("ok"):
        print(f"set_remote_config failed: {reply.get('error', 'unknown_error')}", file=sys.stderr)
        return 1
    print(json.dumps({"ok": True}))
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="veyra-remote-display",
        description="Manage Nadi OS native dynamic virtual displays.",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    p_start = sub.add_parser("start", help="Create or resize a native virtual display output")
    p_start.add_argument("--width", type=int, default=None, help="Physical width (defaults to $VEYRA_VIRTUAL_WIDTH or 1920)")
    p_start.add_argument("--height", type=int, default=None, help="Physical height (defaults to $VEYRA_VIRTUAL_HEIGHT or 1080)")
    p_start.add_argument("--fps", type=float, default=None, help="Refresh rate Hz (defaults to $VEYRA_VIRTUAL_FPS or 60)")
    p_start.add_argument("--scale", type=float, default=None, help="Prism scale factor (auto-selected when omitted)")
    p_start.add_argument("--name", default=DEFAULT_OUTPUT_NAME, help=f"Virtual output name (default: {DEFAULT_OUTPUT_NAME})")
    mode_group = p_start.add_mutually_exclusive_group()
    mode_group.add_argument("--exclusive", action="store_true", help="Blank physical monitors while active (default)")
    mode_group.add_argument("--extend", action="store_true", help="Keep physical monitors active alongside virtual output")
    p_start.set_defaults(func=cmd_start)

    p_stop = sub.add_parser("stop", help="Destroy a virtual output and restore physical monitors")
    p_stop.add_argument("--name", default=DEFAULT_OUTPUT_NAME, help=f"Virtual output name (default: {DEFAULT_OUTPUT_NAME})")
    p_stop.set_defaults(func=cmd_stop)

    p_status = sub.add_parser("status", help="Inspect active virtual outputs and remote policy state")
    p_status.set_defaults(func=cmd_status)

    p_cfg = sub.add_parser("config", help="Update compositor remote display policies")
    p_cfg.add_argument("--physical-dpms-off", type=parse_bool, default=None, help="true|false")
    p_cfg.add_argument("--allow-lock-screen", type=parse_bool, default=None, help="true|false")
    p_cfg.set_defaults(func=cmd_config)

    return parser


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())
