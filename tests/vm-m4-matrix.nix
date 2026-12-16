{ self, pkgs }:

let
  screencastHelper = "${self.inputs.veyra.packages.x86_64-linux.veyra-portal}/lib/veyra-portal/veyra-screencast-helper";
  veyraShellDir = "${self.inputs.veyra.packages.x86_64-linux.veyra-shell}/etc/xdg/quickshell/caelestia";
in
pkgs.testers.runNixOSTest {
  name = "nadi-vm-m4-matrix";

  nodes.machine = { ... }: {
    imports = [ self.nixosModules.nadi-os ];

    networking.hostName = "nadi-m4-vm";
    system.stateVersion = "25.05";

    nadi = {
      enable = true;
      greeter = {
        enable = true;
        mode = "session-lock";
        defaultUser = "nadi";
      };
    };

    users.users.nadi = {
      isNormalUser = true;
      extraGroups = [ "wheel" "video" "input" "seat" "networkmanager" ];
      initialPassword = "nadi";
    };

    boot.kernelParams = [
      "video=Virtual-1:1920x1080e"
      "video=Virtual-2:1280x720e"
    ];

    virtualisation = {
      memorySize = 6144;
      cores = 4;
      qemu.options = [
        "-vga none"
        "-device virtio-vga,max_outputs=2"
      ];
    };
  };

  testScript = ''
    import json
    import shlex
    import time

    def read_ipc_state():
        return machine.succeed(
            'su -s /bin/sh nadi -c "${pkgs.python3}/bin/python3 -c \'import glob, json, socket; '
            'p = sorted(glob.glob(\\"/run/user/1000/veyra-ipc-*.sock\\"))[0]; '
            's = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); '
            's.settimeout(5); s.connect(p); '
            'print(json.dumps(json.loads(s.makefile().readline())))\'"'
        ).strip()

    def send_ipc(payload):
        payload_json = json.dumps(payload)
        script = (
            "import glob, json, socket, sys\n"
            "p = sorted(glob.glob('/run/user/1000/veyra-ipc-*.sock'))[0]\n"
            "s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)\n"
            "s.settimeout(5)\n"
            "s.connect(p)\n"
            "f = s.makefile('r')\n"
            "f.readline()\n"
            "s.sendall((sys.argv[1] + '\\n').encode())\n"
            "while True:\n"
            "    msg = json.loads(f.readline())\n"
            "    if msg.get('type') == 'reply':\n"
            "        print(json.dumps(msg))\n"
            "        break\n"
        )
        inner = "${pkgs.python3}/bin/python3 -c " + shlex.quote(script) + " " + shlex.quote(payload_json)
        out = machine.succeed("su -s /bin/sh nadi -c " + shlex.quote(inner)).strip()
        reply = json.loads(out)
        assert reply.get("ok") is True, f"IPC command {payload} failed: {reply}"
        return reply

    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("greetd.service")
    machine.wait_for_file("/dev/dri/card0")

    # Wait for graphical session and unlock via PAM
    deadline = time.time() + 60
    while time.time() < deadline:
        rc_comp, _ = machine.execute("pgrep -u nadi -f '/bin/[.]?veyra-compositor'")
        rc_shell, _ = machine.execute("pgrep -u nadi -f 'etc/xdg/quickshell/caelestia'")
        rc_wl, wl_out = machine.execute("ls /run/user/1000/wayland-* 2>/dev/null | head -n1")
        if rc_comp == 0 and rc_shell == 0 and rc_wl == 0 and wl_out.strip():
            break
        time.sleep(1.5)
    else:
        raise AssertionError("Veyra session failed to start in M4 matrix VM")

    time.sleep(4)
    machine.send_chars("nadi\n")
    unlock_deadline = time.time() + 20
    while time.time() < unlock_deadline:
        st = json.loads(read_ipc_state())
        if st.get("locked") is False:
            break
        time.sleep(0.5)
    else:
        raise AssertionError("Failed to unlock session in M4 matrix VM")

    time.sleep(2)

    # 1. Verify dual-output DRM/KMS & mixed-DPI per-output Prism policy
    st = json.loads(read_ipc_state())
    outputs = st.get("outputs", [])
    print(f"Initial DRM outputs ({len(outputs)}): {outputs}")
    assert len(outputs) == 2, f"Expected 2 connected DRM outputs on virtio-vga, got {len(outputs)}: {outputs}"
    out_names = [o["name"] for o in outputs]

    send_ipc({
        "version": 1,
        "cmd": "set_output_policy",
        "output": out_names[0],
        "scale": 1.5,
        "prism_mode": "supersample",
        "render_scale": None,
    })
    send_ipc({
        "version": 1,
        "cmd": "set_output_policy",
        "output": out_names[1],
        "scale": 2.0,
        "prism_mode": "native-integer",
        "render_scale": None,
    })

    st_mixed = json.loads(read_ipc_state())
    by_name = {o["name"]: o for o in st_mixed["outputs"]}
    print(f"Mixed-DPI Prism policies: {by_name}")
    assert "Supersample" in by_name[out_names[0]]["effective_strategy"], by_name[out_names[0]]
    assert by_name[out_names[1]]["effective_strategy"] == "NativeInteger", by_name[out_names[1]]

    prev_active = st_mixed["output"]["name"]
    send_ipc({"version": 1, "cmd": "cycle_output"})
    st_cycled = json.loads(read_ipc_state())
    assert st_cycled["output"]["name"] != prev_active, f"cycle_output did not switch active output: {st_cycled['output']}"

    # 2. Launch first-party apps (veyra-files, veyra-viewer, veyra-capture) + verify Nadi OS bare titles
    wl_disp = machine.succeed("ls /run/user/1000/wayland-* | head -n1 | xargs basename").strip()
    ipc_sock = machine.succeed("ls /run/user/1000/veyra-ipc-*.sock | head -n1").strip()
    user_env = (
        f"XDG_RUNTIME_DIR=/run/user/1000 "
        f"DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus "
        f"WAYLAND_DISPLAY={wl_disp} "
        f"VEYRA_IPC_SOCKET={ipc_sock}"
    )

    machine.succeed(
        f"su -s /bin/sh nadi -c '{user_env} nohup veyra-files /home/nadi >/tmp/files.log 2>&1 &'"
    )
    machine.succeed(
        f"su -s /bin/sh nadi -c '{user_env} nohup veyra-viewer /run/current-system/sw/share/veyra/wallpapers/veyra-prism-dark.png >/tmp/viewer.log 2>&1 &'"
    )
    machine.succeed(
        f"su -s /bin/sh nadi -c '{user_env} nohup veyra-capture >/tmp/capture.log 2>&1 &'"
    )

    apps_deadline = time.time() + 25
    mapped_titles = []
    while time.time() < apps_deadline:
        snap = json.loads(read_ipc_state())
        wins = snap.get("windows", [])
        mapped_titles = [w.get("title", "") for w in wins]
        app_ids = [w.get("app_id", "") for w in wins]
        if len(wins) >= 3 and any("Files" in t or "文件" in t for t in mapped_titles):
            print(f"Mapped windows ({len(wins)}): titles={mapped_titles}, app_ids={app_ids}")
            break
        time.sleep(1)
    else:
        raise AssertionError(f"First-party apps did not map cleanly; windows={mapped_titles}")

    for title in mapped_titles:
        assert not title.startswith("Veyra "), f"Nadi OS bare-title rule violated: '{title}'"

    time.sleep(1)
    machine.screenshot("m4-dual-output-apps")

    # Verify veyra-files --chooser mode maps cleanly
    chooser_req = json.dumps({"title": "Open", "current_folder": "/home/nadi"})
    chooser_cmd = f"{user_env} nohup veyra-files --chooser --req {shlex.quote(chooser_req)} >/tmp/chooser.log 2>&1 &"
    machine.succeed("su -s /bin/sh nadi -c " + shlex.quote(chooser_cmd))
    chooser_deadline = time.time() + 15
    chooser_mapped = False
    chooser_snap = {}
    while time.time() < chooser_deadline:
        chooser_snap = json.loads(read_ipc_state())
        wins = chooser_snap.get("windows", [])
        if len(wins) >= 4 or any(w.get("title") == "Open" for w in wins):
            chooser_mapped = True
            break
        time.sleep(0.5)
    if not chooser_mapped:
        print("=== CHOOSER LOG ===")
        print(machine.succeed("cat /tmp/chooser.log || true"))
        raise AssertionError(f"Chooser window failed to map: {chooser_snap.get('windows')}")
    machine.succeed("pkill -u nadi -f 'veyra-(files|viewer|capture)' || true")
    time.sleep(1)

    # 3. Verify PipeWire + WirePlumber + veyra-screencast-helper streaming + grim fail-closed
    machine.succeed("su -s /bin/sh nadi -c 'XDG_RUNTIME_DIR=/run/user/1000 systemctl --user is-active pipewire.service wireplumber.service'")
    caps_json = json.loads(machine.succeed("${screencastHelper} --check-caps").strip())
    assert caps_json.get("status") == "ok", f"Unexpected screencast caps: {caps_json}"
    print(f"Screencast caps: {caps_json}")

    # Test live PipeWire ScreenCast node creation over zwlr_screencopy_manager_v1
    sc_test = "\n".join([
        "import json, os, signal, subprocess",
        "env = dict(os.environ)",
        "p = subprocess.Popen(['${screencastHelper}', '--fps', '15'], stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=env)",
        "line = p.stdout.readline().strip()",
        "assert line, f'helper exited early: rc={p.poll()} err={p.stderr.read()}'",
        "info = json.loads(line)",
        "assert isinstance(info.get('node_id'), int) and info['node_id'] > 0, info",
        "pw_nodes = subprocess.check_output(['${pkgs.pipewire}/bin/pw-cli', 'ls', 'Node'], text=True)",
        "assert 'veyra-screencast' in pw_nodes, f'missing node in pw-cli: {pw_nodes}'",
        "p.send_signal(signal.SIGTERM)",
        "rc = p.wait(timeout=5)",
        "print(json.dumps({'helper': info, 'exit_code': rc}))",
    ])
    sc_inner = f"{user_env} ${pkgs.python3}/bin/python3 -c {shlex.quote(sc_test)}"
    sc_out = machine.succeed("su -s /bin/sh nadi -c " + shlex.quote(sc_inner)).strip()
    print(f"Live PipeWire ScreenCast verification: {sc_out}")

    # Verify grim screenshot succeeds when unlocked and fails closed when locked
    machine.succeed(f"su -s /bin/sh nadi -c '{user_env} grim /tmp/m4-shot.png && test -s /tmp/m4-shot.png'")
    machine.succeed(f"su -s /bin/sh nadi -c '{user_env} ${pkgs.quickshell}/bin/qs ipc --path ${veyraShellDir} call lock lock'")
    time.sleep(2)
    locked_snap = json.loads(read_ipc_state())
    assert locked_snap.get("locked") is True, f"Session did not lock cleanly: {locked_snap}"
    rc_grim_locked, _ = machine.execute(f"su -s /bin/sh nadi -c '{user_env} grim /tmp/m4-shot-locked.png'")
    assert rc_grim_locked != 0, "grim must fail closed while compositor is locked!"
    machine.send_chars("nadi\n")
    time.sleep(2)
    assert json.loads(read_ipc_state()).get("locked") is False, "Failed re-unlocking after lock fail-closed check"

    # 4. Verify fcitx5 IME + native Wayland IM env + DPMS toggle
    machine.succeed(f"su -s /bin/sh nadi -c '{user_env} fcitx5-remote'")
    shell_env = machine.succeed("tr '\\0' '\\n' < /proc/$(pgrep -u nadi -f 'etc/xdg/quickshell/caelestia' | head -n1)/environ")
    assert "GTK_IM_MODULE=" not in shell_env, "Legacy GTK_IM_MODULE should be stripped for Wayland text-input-v3"
    assert "QT_IM_MODULE=" not in shell_env, "Legacy QT_IM_MODULE should be stripped for Wayland text-input-v3"
    assert "QT_IM_MODULES=wayland" in shell_env, f"Missing QT_IM_MODULES=wayland in shell env:\n{shell_env}"

    send_ipc({"version": 1, "cmd": "set_dpms", "enabled": False})
    time.sleep(0.5)
    send_ipc({"version": 1, "cmd": "set_dpms", "enabled": True})
    time.sleep(0.5)

    # 5. Final stability checks: zero Quickshell crashes & zero core dumps
    crashes = machine.succeed("ls -A /home/nadi/.cache/quickshell/crashes 2>/dev/null || true").strip()
    assert crashes == "", f"Quickshell crash directory not empty: {crashes}"
    coredumps = machine.succeed("journalctl _COMM=systemd-coredump -b --no-pager -q || true").strip()
    assert coredumps == "", f"Unexpected core dumps in M4 matrix VM:\n{coredumps}"
  '';
}
