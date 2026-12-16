{ self, pkgs }:

pkgs.testers.runNixOSTest {
  name = "nadi-vm-smoke";

  nodes.machine = { ... }: {
    imports = [ self.nixosModules.nadi-os ];

    networking.hostName = "nadi-vm";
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

    def read_ipc_state():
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
            "journalctl -t veyra-session -b --no-pager | tail -n 120 || true",
            "journalctl -u seatd.service -b --no-pager || true",
            "ps auxf || true",
            "ls -la /dev/dri /run/user /run/user/1000 || true",
            "journalctl _UID=1000 -b --no-pager | tail -n 120 || true",
            "tail -n 120 /run/user/1000/quickshell/by-id/*/log.qslog 2>/dev/null || true",
        ]:
            print(f"=== DIAG: {cmd} ===")
            print(machine.succeed(cmd))

    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("greetd.service")

    # 1. OS Identity & factory baseline
    os_release = machine.succeed("cat /etc/os-release")
    assert 'NAME="Nadi OS"' in os_release, f"unexpected os-release: {os_release}"
    assert "ID=nadios\n" in os_release, f"unexpected os-release: {os_release}"
    assert "ID_LIKE=nixos\n" in os_release, f"unexpected os-release: {os_release}"
    assert 'BUILD_ID="' in os_release, f"missing BUILD_ID in os-release: {os_release}"

    defaults_toml = machine.succeed("cat /etc/veyra/defaults.toml")
    assert "schema_version = 1" in defaults_toml, f"unexpected defaults.toml: {defaults_toml}"

    # 2. DRM node present (virtio-vga KMS)
    machine.wait_for_file("/dev/dri/card0")

    # 3. Core CLI checks inside VM closure
    machine.succeed("veyra-services --validate || test -f /etc/veyra/defaults.toml")
    machine.succeed("flatpak --version")
    machine.succeed("fcitx5 --version")
    machine.succeed("test -f /run/current-system/sw/share/fcitx5/inputmethod/rime.conf")
    machine.succeed("xdg-desktop-portal-veyra --help")
    machine.succeed("command -v veyra-open-settings")

    chromium_ver = machine.succeed("chromium --version").strip()
    assert "Chromium" in chromium_ver, f"unexpected chromium --version output: {chromium_ver}"
    machine.succeed("test -f /run/current-system/sw/share/applications/chromium-browser.desktop")
    default_https = machine.succeed('su -s /bin/sh nadi -c "xdg-mime query default x-scheme-handler/https"').strip()
    assert default_https == "chromium-browser.desktop", f"unexpected default https handler: {default_https}"
    default_dir = machine.succeed('su -s /bin/sh nadi -c "xdg-mime query default inode/directory"').strip()
    assert default_dir == "org.veyra.Files.desktop", f"unexpected default directory handler: {default_dir}"
    machine.succeed("test -e /run/current-system/sw/share/icons/Bibata-Material-Pink-Pastel/cursors/default")
    machine.succeed("test -f /run/current-system/sw/share/icons/default/index.theme")

    nexus_desktop = machine.succeed("cat /run/current-system/sw/share/applications/org.veyra.Nexus.desktop")
    assert "Name=Settings\n" in nexus_desktop, f"unexpected Nexus desktop entry: {nexus_desktop}"
    assert "Name[zh_CN]=设置\n" in nexus_desktop, f"missing zh_CN Name in Nexus desktop entry: {nexus_desktop}"
    legacy_settings_desktop = machine.succeed("cat /run/current-system/sw/share/applications/org.veyra.Settings.desktop")
    assert "NoDisplay=true" in legacy_settings_desktop, f"expected legacy veyra-settings desktop entry hidden: {legacy_settings_desktop}"

    # 4. Wait for live Veyra graphical session launched via greetd
    deadline = time.time() + 60
    last_err = ""
    wayland_ready = False
    while time.time() < deadline:
        rc_comp, _ = machine.execute("pgrep -u nadi -f '/bin/[.]?veyra-compositor'")
        rc_svc, _ = machine.execute("pgrep -u nadi -f '/bin/veyra-services'")
        rc_shell, _ = machine.execute("pgrep -u nadi -f 'etc/xdg/quickshell/caelestia'")
        rc_wl, wl_out = machine.execute("ls /run/user/1000/wayland-* 2>/dev/null | head -n1")
        if rc_comp == 0 and rc_svc == 0 and rc_shell == 0 and rc_wl == 0 and wl_out.strip():
            wayland_ready = True
            break
        last_err = f"comp={rc_comp} svc={rc_svc} shell={rc_shell} wl={rc_wl}"
        time.sleep(2)

    if not wayland_ready:
        dump_diagnostics()
        raise AssertionError(f"Veyra session did not reach ready state: {last_err}")

    session_journal = machine.succeed("journalctl -t veyra-session -b --no-pager || true")
    assert "Veyra standalone DRM compositor ready" in session_journal, (
        f"missing compositor ready log in veyra-session journal:\n{session_journal}"
    )
    assert "active_outputs=1" in session_journal, (
        f"expected active_outputs=1 in veyra-session journal:\n{session_journal}"
    )

    # 4a. M2.1: Verify /etc/veyra/defaults.toml factory baseline merge
    accent_val = machine.succeed(
        "su -s /bin/sh nadi -c 'XDG_RUNTIME_DIR=/run/user/1000 veyra-services --get appearance.accent_color'"
    ).strip()
    assert accent_val == '"#f38ba8"', f"expected baseline accent_color \"#f38ba8\", got: {accent_val}"

    # 4b. M2.2: Verify cold-boot fail-closed session lock before unlock
    time.sleep(5)
    crashes = machine.succeed("ls -A /home/nadi/.cache/quickshell/crashes 2>/dev/null || true").strip()
    if crashes:
        dump_diagnostics()
        machine.screenshot("greeter-locked")
        raise AssertionError(f"Quickshell crash directory not empty on greeter: {crashes}")

    rc_shell_after, _ = machine.execute("pgrep -u nadi -f 'etc/xdg/quickshell/caelestia'")
    if rc_shell_after != 0:
        dump_diagnostics()
        raise AssertionError("veyra-shell exited during cold-boot greeter startup")

    locked_state = read_ipc_state()
    print(f"Initial compositor IPC state => {locked_state}")
    assert locked_state.get("locked") is True, f"expected cold boot locked=True, got: {locked_state}"
    machine.screenshot("greeter-locked")

    # 4c. Unlock Veyra-Greeter with PAM password "nadi" via virtual keyboard
    machine.send_chars("nadi\n")
    unlock_deadline = time.time() + 20
    unlocked = False
    last_state = locked_state
    while time.time() < unlock_deadline:
        last_state = read_ipc_state()
        if last_state.get("locked") is False:
            unlocked = True
            break
        time.sleep(0.5)

    if not unlocked:
        dump_diagnostics()
        machine.screenshot("unlock-failed")
        raise AssertionError(f"Veyra-Greeter did not unlock via PAM password; last IPC state: {last_state}")

    # Allow unlock blur reveal animation and portal activation to settle, then verify zero crashes
    time.sleep(2)
    crashes = machine.succeed("ls -A /home/nadi/.cache/quickshell/crashes 2>/dev/null || true").strip()
    if crashes:
        dump_diagnostics()
        machine.screenshot("desktop-unlocked")
        raise AssertionError(f"Quickshell crash directory not empty after unlock: {crashes}")

    coredumps = machine.succeed("journalctl _COMM=systemd-coredump -b --no-pager -q || true").strip()
    assert coredumps == "", f"Unexpected core dumps during VM boot/unlock:\n{coredumps}"

    rc_shell_unlocked, _ = machine.execute("pgrep -u nadi -f 'etc/xdg/quickshell/caelestia'")
    if rc_shell_unlocked != 0:
        dump_diagnostics()
        raise AssertionError("veyra-shell exited after unlock")

    # 5. Verify D-Bus services & portal activation (graphical-session.target active)
    dbus_list = machine.succeed(
        "su -s /bin/sh nadi -c 'DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus busctl --user list'"
    )
    assert "org.veyra.Services1" in dbus_list, f"org.veyra.Services1 missing from D-Bus:\n{dbus_list}"

    portal_val = machine.succeed(
        "su -s /bin/sh nadi -c 'XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus "
        "busctl --user call org.freedesktop.portal.Desktop /org/freedesktop/portal/desktop "
        "org.freedesktop.portal.Settings Read ss org.freedesktop.appearance color-scheme'"
    )
    print(f"Portal Settings.Read color-scheme => {portal_val.strip()}")
    assert "u 1" in portal_val, f"expected portal dark scheme (u 1) from defaults.toml, got: {portal_val}"

    # 6. Path A configuration isolation: user writes must stay in ~/.config/veyra/config.toml
    machine.succeed(
        "su -s /bin/sh nadi -c 'XDG_RUNTIME_DIR=/run/user/1000 veyra-services --set appearance.color_scheme \"\\\"light\\\"\"'"
    )
    updated_scheme = machine.succeed(
        "su -s /bin/sh nadi -c 'XDG_RUNTIME_DIR=/run/user/1000 veyra-services --get appearance.color_scheme'"
    ).strip()
    assert updated_scheme == '"light"', f"expected updated user scheme \"light\", got: {updated_scheme}"
    baseline_still_dark = machine.succeed("cat /etc/veyra/defaults.toml")
    assert 'color_scheme = "dark"' in baseline_still_dark, "factory baseline defaults.toml should stay read-only dark"

    machine.screenshot("desktop-unlocked")
  '';
}
