#!/usr/bin/env python3
import grp
import json
import os
import pwd
import re
import shutil
import subprocess
import sys

OOBE_PENDING_PATH = "/var/lib/nadi/oobe-pending"
STATE_PATH = "/etc/nadi/state.json"
FLAKE_REF = "/etc/nadi#nadi"

RESERVED_USERS = {"root", "greeter", "live", "nobody"}
USER_RE = re.compile(r"^[a-z_][a-z0-9_-]{0,31}$")
HOST_RE = re.compile(r"^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?$")
HEX_RE = re.compile(r"^#[0-9a-fA-F]{6}$")


def emit_progress(pct: int, stage: str) -> None:
    print(f"PROGRESS:{pct}:{stage}", flush=True)


def run_checked(cmd: list[str], input_text: str | None = None) -> None:
    res = subprocess.run(cmd, input=input_text, text=True)
    if res.returncode != 0:
        raise RuntimeError(f"Command failed ({res.returncode}): {' '.join(cmd)}")


def atomic_write(path: str, content: str, mode: int = 0o644) -> None:
    parent = os.path.dirname(path)
    os.makedirs(parent, exist_ok=True)
    tmp = f"{path}.tmp.{os.getpid()}"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(content)
        f.flush()
        os.fsync(f.fileno())
    os.chmod(tmp, mode)
    os.replace(tmp, path)


def main() -> int:
    if os.geteuid() != 0:
        print("nadi-oobe-apply must run as root", file=sys.stderr)
        return 1

    if not os.path.exists(OOBE_PENDING_PATH):
        print("OOBE is not pending; refusing to modify system", file=sys.stderr)
        return 1

    if len(sys.argv) < 2:
        print("Usage: nadi-oobe-apply <payload.json>", file=sys.stderr)
        return 2

    payload_path = sys.argv[1]
    try:
        with open(payload_path, "r", encoding="utf-8") as f:
            cfg = json.load(f)
    finally:
        try:
            os.remove(payload_path)
        except OSError:
            pass

    username = str(cfg.get("username", "")).strip()
    full_name = str(cfg.get("fullName", "")).strip() or username
    password = str(cfg.get("password", ""))
    hostname = str(cfg.get("hostname", "nadi")).strip()
    timezone = str(cfg.get("timezone", "Asia/Shanghai")).strip()
    language = "zh_CN" if str(cfg.get("language", "zh_CN")) == "zh_CN" else "en_US"
    color_scheme = "light" if str(cfg.get("colorScheme", "dark")) == "light" else "dark"
    accent_color = str(cfg.get("accentColor", "#f38ba8")).strip().lower()
    dynamic_wall = bool(cfg.get("dynamicWallpaper", False))
    scale = float(cfg.get("scale", 1.0))
    greeter_mode = (
        "greetd-handoff"
        if str(cfg.get("greeterMode", "session-lock")) == "greetd-handoff"
        else "session-lock"
    )
    flatpak_enable = bool(cfg.get("flatpakEnable", True))
    linyaps_enable = bool(cfg.get("linyapsEnable", True))
    xwayland_enable = bool(cfg.get("xwaylandEnable", False))

    if not USER_RE.match(username) or username in RESERVED_USERS:
        print(f"Invalid username: {username}", file=sys.stderr)
        return 1
    if not password:
        print("Password must not be empty", file=sys.stderr)
        return 1
    if not HOST_RE.match(hostname):
        print(f"Invalid hostname: {hostname}", file=sys.stderr)
        return 1
    if not HEX_RE.match(accent_color):
        accent_color = "#f38ba8"
    if scale not in (1.0, 1.25, 1.5, 1.75, 2.0):
        scale = 1.0
    if not re.match(r"^[A-Za-z0-9_+-]+(?:/[A-Za-z0-9_+-]+)*$", timezone):
        timezone = "UTC"

    emit_progress(15, "timezone")
    subprocess.run(["timedatectl", "set-timezone", timezone], check=False)
    subprocess.run(["hostnamectl", "set-hostname", hostname], check=False)

    emit_progress(30, "user")
    user_exists = subprocess.run(["id", username], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0
    shell_bin = "/run/current-system/sw/bin/bash"
    if not user_exists:
        desired_groups = ["wheel", "networkmanager", "video", "audio", "input", "seat", "kvm", "render"]
        existing_groups: list[str] = []
        for g in desired_groups:
            try:
                grp.getgrnam(g)
                existing_groups.append(g)
            except KeyError:
                pass
        cmd = ["useradd", "-m", "-c", full_name]
        try:
            grp.getgrnam("users")
            cmd.extend(["-g", "users"])
        except KeyError:
            pass
        if existing_groups:
            cmd.extend(["-G", ",".join(existing_groups)])
        cmd.extend(["-s", shell_bin, username])
        run_checked(cmd)
    run_checked(["chpasswd"], input_text=f"{username}:{password}\n")

    emit_progress(45, "desktop_config")
    pw = pwd.getpwnam(username)
    config_dir = os.path.join(pw.pw_dir, ".config", "veyra")
    os.makedirs(config_dir, exist_ok=True)
    dark_wall = "/run/current-system/sw/share/backgrounds/nadi/nadi-os-wallpaper-dark-8k.png"
    light_wall = "/run/current-system/sw/share/backgrounds/nadi/nadi-os-wallpaper-light-8k.png"
    active_wall = light_wall if color_scheme == "light" else dark_wall
    toml_text = (
        "schema_version = 1\n\n"
        "[appearance]\n"
        f'color_scheme = "{color_scheme}"\n'
        f'accent_color = "{accent_color}"\n'
        f"dynamic_wallpaper_colors = {'true' if dynamic_wall else 'false'}\n\n"
        "[display]\n"
        f"default_scale = {scale:.2f}\n\n"
        "[shell]\n"
        f'language = "{language}"\n'
        f'wallpaper_path = "{active_wall}"\n'
        f'wallpaper_dark_path = "{dark_wall}"\n'
        f'wallpaper_light_path = "{light_wall}"\n'
    )
    atomic_write(os.path.join(config_dir, "config.toml"), toml_text, mode=0o644)
    for root, dirs, files in os.walk(os.path.join(pw.pw_dir, ".config")):
        os.chown(root, pw.pw_uid, pw.pw_gid)
        for d in dirs:
            os.chown(os.path.join(root, d), pw.pw_uid, pw.pw_gid)
        for fn in files:
            os.chown(os.path.join(root, fn), pw.pw_uid, pw.pw_gid)

    emit_progress(60, "system_state")
    state = {
        "schema_version": 1,
        "hostName": hostname,
        "locale": "zh_CN.UTF-8" if language == "zh_CN" else "en_US.UTF-8",
        "nvidiaEnable": False,
        "nvidiaOpen": True,
        "flatpakEnable": flatpak_enable,
        "linyapsEnable": linyaps_enable,
        "xwaylandEnable": xwayland_enable,
        "greeterMode": greeter_mode,
        "defaultUser": username,
        "extraPackages": [],
    }
    if os.path.exists(STATE_PATH):
        try:
            with open(STATE_PATH, "r", encoding="utf-8") as f:
                existing = json.load(f)
            if isinstance(existing, dict):
                state["nvidiaEnable"] = bool(existing.get("nvidiaEnable", False))
                state["nvidiaOpen"] = bool(existing.get("nvidiaOpen", True))
                state["extraPackages"] = list(existing.get("extraPackages", []))
        except Exception:
            pass

    atomic_write(STATE_PATH, json.dumps(state, indent=2) + "\n", mode=0o644)

    emit_progress(75, "nixos_rebuild")
    run_checked(["nixos-rebuild", "switch", "--offline", "--flake", FLAKE_REF])

    emit_progress(95, "cleanup")
    if os.path.exists(OOBE_PENDING_PATH):
        os.remove(OOBE_PENDING_PATH)
    emit_progress(100, "done")
    return 0


if __name__ == "__main__":
    sys.exit(main())
