{ config, lib, pkgs, ... }:

let
  cfg = config.nadi.greeter;

  handoffSocket = "/run/veyra-greeter/handoff.sock";

  greeterLauncher = pkgs.writeScript "veyra-greeter-launcher" ''
    #!${pkgs.python3}/bin/python3
    import glob
    import os
    import subprocess
    import sys
    import time

    def wait_for_plymouth_and_drm():
        # Wait up to 3s for plymouthd to finish releasing DRM master if still running
        deadline_ply = time.monotonic() + 3.0
        while time.monotonic() < deadline_ply:
            res = subprocess.run(
                ["${pkgs.procps}/bin/pgrep", "-x", "plymouthd"],
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
            )
            if res.returncode != 0:
                break
            time.sleep(0.1)

        # Wait up to 5s for at least one DRM connector with a connected display
        # (prevents a fast headless iGPU probe from beating a slower dGPU probe)
        deadline_drm = time.monotonic() + 5.0
        while time.monotonic() < deadline_drm:
            for status_path in glob.glob("/sys/class/drm/card*-*/status"):
                try:
                    with open(status_path, "r", encoding="utf-8", errors="ignore") as f:
                        if f.read().strip() == "connected":
                            return
                except OSError:
                    pass
            time.sleep(0.1)

    wait_for_plymouth_and_drm()

    handoff_sock = "${handoffSocket}"
    runtime_dir = os.environ.get("XDG_RUNTIME_DIR") or "/run/veyra-greeter/runtime"
    os.makedirs(runtime_dir, mode=0o700, exist_ok=True)
    os.environ["XDG_RUNTIME_DIR"] = runtime_dir
    os.environ.setdefault("QT_QPA_PLATFORM", "wayland")
    os.environ.setdefault(
        "VEYRA_GREETER_WALLPAPER",
        "/run/current-system/sw/share/backgrounds/nadi/nadi-os-wallpaper-dark-8k.png",
    )

    r_fd, w_fd = os.pipe()
    os.set_inheritable(w_fd, True)

    logger = subprocess.Popen(
        ["systemd-cat", "-t", "veyra-greeter-compositor"],
        stdin=subprocess.PIPE,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        start_new_session=True,
    )

    oobe_mode = os.path.exists("/var/lib/nadi/oobe-pending")
    client_bin = "nadi-oobe" if oobe_mode else "veyra-greeter"

    comp_cmd = [
        "veyra-compositor",
        "--backend", "drm",
        "--greeter",
        "--handoff-socket", handoff_sock,
        "--handoff-ready-fd", str(w_fd),
        "--handoff-timeout-ms", "3500",
    ]
    if oobe_mode:
        comp_cmd.extend(["--scale", "auto"])
    comp_cmd.extend([
        "--spawn",
        client_bin,
        "--handoff-socket", handoff_sock,
        "--session-cmd", f"veyra-session --handoff-socket {handoff_sock}",
    ])

    comp = subprocess.Popen(
        comp_cmd,
        stdin=subprocess.DEVNULL,
        stdout=logger.stdin,
        stderr=subprocess.STDOUT,
        pass_fds=(w_fd,),
        start_new_session=True,
    )
    os.close(w_fd)
    if logger.stdin is not None:
        logger.stdin.close()

    with os.fdopen(r_fd, "r", encoding="utf-8", errors="replace") as pipe_r:
        line = pipe_r.readline()

    if line.strip() == "HANDOFF_READY":
        sys.exit(0)

    rc = comp.wait()
    sys.exit(rc if rc != 0 else 1)
  '';
in
{
  options.nadi.greeter = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable Veyra-Greeter zero-black-screen boot/login integration";
    };

    mode = lib.mkOption {
      type = lib.types.enum [ "session-lock" "greetd-handoff" ];
      default = "session-lock";
      description = ''
        session-lock: launch user's veyra-compositor locked before desktop maps (0 ms CRTC transition).
        greetd-handoff: overlapping DRM master handoff from veyra-compositor --greeter to user compositor.
      '';
    };

    defaultUser = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Primary user for single-user session-lock startup";
    };
  };

  config = lib.mkIf (config.nadi.enable && cfg.enable) {
    # Silent boot -> Plymouth -> Greeter without framebuffer blanking
    boot.plymouth.enable = lib.mkDefault true;
    boot.consoleLogLevel = lib.mkDefault 3;

    security.pam.services.veyra-lock = lib.mkDefault { };

    systemd.tmpfiles.rules = [
      "d /var/lib/nadi/greeter-state 0775 root users -"
    ] ++ lib.optionals (cfg.mode == "greetd-handoff" || cfg.defaultUser == null) [
      "d /run/veyra-greeter 0775 greeter video -"
    ];

    users.users = lib.mkIf (cfg.mode == "greetd-handoff" || cfg.defaultUser == null) {
      greeter.extraGroups = [
        "video"
        "input"
        "seat"
        "render"
      ];
    };

    systemd.services.plymouth-quit-wait = lib.mkIf config.boot.plymouth.enable {
      after = [ "plymouth-quit.service" ];
      wants = [ "plymouth-quit.service" ];
    };

    services.greetd = {
      enable = lib.mkDefault true;
      settings =
        if cfg.mode == "session-lock" && cfg.defaultUser != null then
          {
            default_session = {
              command = "${pkgs.writeShellScript "veyra-locked-session" ''
                exec > >(${pkgs.systemd}/bin/systemd-cat -t veyra-session) 2>&1
                i=0
                while [ "$i" -lt 50 ]; do
                  for st in /sys/class/drm/card*-*/status; do
                    if [ -r "$st" ] && [ "$(${pkgs.coreutils}/bin/cat "$st" 2>/dev/null)" = "connected" ]; then
                      break 2
                    fi
                  done
                  ${pkgs.coreutils}/bin/sleep 0.1
                  i=$((i + 1))
                done
                j=0
                while [ "$j" -lt 30 ]; do
                  ${pkgs.procps}/bin/pgrep -x plymouthd >/dev/null 2>&1 || break
                  ${pkgs.coreutils}/bin/sleep 0.1
                  j=$((j + 1))
                done
                export VEYRA_START_LOCKED=1
                export VEYRA_PAM_SERVICE=veyra-lock
                exec veyra-session --start-locked
              ''}";
              user = cfg.defaultUser;
            };
          }
        else
          {
            default_session = {
              command = "${greeterLauncher}";
              user = "greeter";
            };
          };
    };

    systemd.services.greetd = {
      after = [
        "systemd-logind.service"
        "systemd-udev-trigger.service"
      ] ++ lib.optionals config.boot.plymouth.enable [
        "plymouth-quit.service"
        "plymouth-quit-wait.service"
      ];
      wants = lib.optionals config.boot.plymouth.enable [
        "plymouth-quit.service"
        "plymouth-quit-wait.service"
      ];
      serviceConfig = {
        Restart = lib.mkForce "always";
        RestartSec = 1;
      };
    };
  };
}
