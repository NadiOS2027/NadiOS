{ self, pkgs }:

pkgs.testers.runNixOSTest {
  name = "nadi-vm-greeter-handoff";

  nodes.machine = { ... }: {
    imports = [ self.nixosModules.nadi-os ];

    networking.hostName = "nadi-handoff-vm";
    system.stateVersion = "25.05";

    nadi = {
      enable = true;
      greeter = {
        enable = true;
        mode = "greetd-handoff";
      };
    };

    users.users.nadi = {
      isNormalUser = true;
      uid = 1000;
      extraGroups = [ "wheel" "video" "input" "seat" "networkmanager" ];
      initialPassword = "nadi";
    };

    users.users.alice = {
      isNormalUser = true;
      uid = 1001;
      extraGroups = [ "wheel" "video" "input" "seat" "networkmanager" ];
      initialPassword = "alice";
    };

    virtualisation = {
      memorySize = 4096;
      cores = 4;
      qemu.options = [
        "-vga none"
        "-device virtio-vga"
      ];
    };
  };

  testScript = ''
    import json
    import time

    def read_user_ipc_state():
        out = machine.succeed(
            'su -s /bin/sh nadi -c "${pkgs.python3}/bin/python3 -c \'import glob, json, socket; '
            'p = sorted(glob.glob(\\"/run/user/1000/veyra-ipc-*.sock\\"))[0]; '
            's = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM); '
            's.settimeout(3); s.connect(p); '
            'print(json.dumps(json.loads(s.makefile().readline())))\'"'
        ).strip()
        return json.loads(out)

    def dump_diagnostics():
        for cmd in [
            "systemctl --failed || true",
            "systemctl status greetd.service --no-pager || true",
            "journalctl -u greetd.service -b --no-pager || true",
            "journalctl -t veyra-greeter-compositor -b --no-pager || true",
            "journalctl _UID=1000 -b --no-pager | tail -n 120 || true",
            "ps auxf || true",
            "ls -la /dev/dri /run/veyra-greeter /run/user /run/user/1000 || true",
        ]:
            print(f"=== DIAG: {cmd} ===")
            print(machine.succeed(cmd))

    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("greetd.service")
    machine.wait_for_file("/dev/dri/card0")
    machine.wait_for_file("/run/veyra-greeter/handoff.sock")

    # 1. Wait for greeter compositor + veyra-greeter UI running under user 'greeter'
    deadline = time.time() + 45
    greeter_ready = False
    last_err = ""
    while time.time() < deadline:
        rc_comp, _ = machine.execute("pgrep -u greeter -f 'veyra-compositor.*--greeter'")
        rc_ui, _ = machine.execute("pgrep -u greeter -f 'veyra-greeter'")
        if rc_comp == 0 and rc_ui == 0:
            greeter_ready = True
            break
        last_err = f"comp={rc_comp} ui={rc_ui}"
        time.sleep(1)

    if not greeter_ready:
        dump_diagnostics()
        raise AssertionError(f"Veyra-Greeter Path 2 did not reach ready state: {last_err}")

    time.sleep(3)
    machine.screenshot("greeter-handoff-login")

    # 2. Reject wrong password and verify greeter stays active without spawning user session
    machine.send_chars("wrongpass\n")
    time.sleep(2)
    rc_still_greeter, _ = machine.execute("pgrep -u greeter -f 'veyra-greeter'")
    rc_user_premature, _ = machine.execute("pgrep -u nadi -f 'veyra-compositor'")
    if rc_still_greeter != 0 or rc_user_premature == 0:
        dump_diagnostics()
        raise AssertionError("Greeter did not remain active or user session spawned on wrong password")

    # 3. Authenticate default selected user ('nadi') with valid password via virtual keyboard
    machine.send_chars("nadi\n")

    user_deadline = time.time() + 60
    user_ready = False
    last_user_err = ""
    while time.time() < user_deadline:
        rc_comp, _ = machine.execute("pgrep -u nadi -f '/bin/[.]?veyra-compositor'")
        rc_svc, _ = machine.execute("pgrep -u nadi -f '/bin/veyra-services'")
        rc_shell, _ = machine.execute("pgrep -u nadi -f 'etc/xdg/quickshell/caelestia'")
        rc_wl, wl_out = machine.execute("ls /run/user/1000/wayland-* 2>/dev/null | head -n1")
        if rc_comp == 0 and rc_svc == 0 and rc_shell == 0 and rc_wl == 0 and wl_out.strip():
            user_ready = True
            break
        last_user_err = f"comp={rc_comp} svc={rc_svc} shell={rc_shell} wl={rc_wl}"
        time.sleep(1.5)

    if not user_ready:
        dump_diagnostics()
        machine.screenshot("greeter-handoff-failed")
        raise AssertionError(f"User session did not come up after greetd-handoff login: {last_user_err}")

    # Allow blurred entrance reveal animation (80ms delay + 420ms unblur/zoom) to complete
    time.sleep(3)

    # 4. Verify outgoing greeter compositor released DRM and exited cleanly
    rc_lingering, _ = machine.execute("pgrep -u greeter -f 'veyra-compositor.*--greeter'")
    if rc_lingering == 0:
        dump_diagnostics()
        raise AssertionError("Outgoing greeter compositor still lingering after handoff")

    ipc_state = read_user_ipc_state()
    assert ipc_state.get("locked") is False, f"greetd-handoff desktop should enter unlocked, got: {ipc_state}"
    assert ipc_state.get("greeter_mode") is False, f"user compositor should not be in greeter_mode: {ipc_state}"

    # 5. Inspect KMS handoff telemetry logged by both sides
    greeter_log = machine.succeed("journalctl -t veyra-greeter-compositor -b --no-pager")
    print("=== GREETER COMPOSITOR LOG ===")
    print(greeter_log)
    assert "Veyra DRM greeter handoff completed" in greeter_log, "Missing greeter handoff completion telemetry"
    assert 'outcome="handoff_done"' in greeter_log, f"Expected handoff_done telemetry, got:\n{greeter_log}"

    user_log = machine.succeed("journalctl _UID=1000 -b --no-pager")
    print("=== USER RECEIVER TELEMETRY ===")
    for line in user_log.splitlines():
        if "Veyra DRM handoff receiver" in line or "Veyra standalone DRM" in line:
            print(line)

    # 6. Verify org.veyra.Services1 active and zero crashes / core dumps
    dbus_list = machine.succeed(
        "su -s /bin/sh nadi -c 'DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus busctl --user list'"
    )
    assert "org.veyra.Services1" in dbus_list, f"org.veyra.Services1 missing:\n{dbus_list}"

    crashes = machine.succeed("ls -A /home/nadi/.cache/quickshell/crashes 2>/dev/null || true").strip()
    assert crashes == "", f"Quickshell crashes detected after handoff: {crashes}"

    coredumps = machine.succeed("journalctl _COMM=systemd-coredump -b --no-pager -q || true").strip()
    assert coredumps == "", f"Unexpected core dumps during greetd-handoff test:\n{coredumps}"

    machine.screenshot("greeter-handoff-desktop")
  '';
}
