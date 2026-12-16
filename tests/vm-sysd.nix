{ self, pkgs }:

let
  nixpkgsPath = self.inputs.nixpkgs;
  veyraPath = self.inputs.veyra;
  m3shapesPath = self.inputs.veyra.inputs.m3shapes;

  guestBaseNix = ./vm-sysd-base.nix;

  templateCustomNix = ../profiles/custom-template.nix;

  guestCustomNix = pkgs.writeText "custom.nix" ''
    { ... }:
    {
      # Managed-override test: pin hostName explicitly in custom.nix
      networking.hostName = "nadi-sysd-test";
    }
  '';

  initialStateJson = pkgs.writeText "state.json" (builtins.toJSON {
    schema_version = 1;
    hostName = "nadi-sysd-test";
    locale = "zh_CN.UTF-8";
    nvidiaEnable = false;
    nvidiaOpen = true;
    flatpakEnable = true;
    xwaylandEnable = false;
    greeterMode = "session-lock";
    extraPackages = [ ];
  });

  targetStateJson = pkgs.writeText "target-state.json" (builtins.toJSON {
    schema_version = 1;
    hostName = "nadi-sysd-test";
    locale = "en_US.UTF-8";
    nvidiaEnable = false;
    nvidiaOpen = true;
    flatpakEnable = true;
    xwaylandEnable = true;
    greeterMode = "session-lock";
    extraPackages = [ ];
  });

  mkTestSystem = stateFile: (self.inputs.nixpkgs.lib.nixosSystem {
    system = "x86_64-linux";
    modules = [
      "${nixpkgsPath}/nixos/modules/virtualisation/qemu-vm.nix"
      "${nixpkgsPath}/nixos/lib/testing/nixos-test-base.nix"
      self.nixosModules.nadi-os
      guestBaseNix
      {
        networking.hostName = "nadi-sysd-test";
        virtualisation.writableStore = true;
        nadi.managedStateFile = stateFile;
      }
    ];
  }).config.system.build.toplevel;

  baselinePrebuilt = mkTestSystem initialStateJson;
  targetPrebuilt = mkTestSystem targetStateJson;

  guestFlakeNix = pkgs.writeText "nadi-test-flake.nix" ''
    {
      inputs = {
        nixpkgs.url = "path:${nixpkgsPath}";
        m3shapes = {
          url = "path:${m3shapesPath}";
          inputs.nixpkgs.follows = "nixpkgs";
        };
        veyra = {
          url = "path:${veyraPath}";
          inputs.nixpkgs.follows = "nixpkgs";
          inputs.m3shapes.follows = "m3shapes";
        };
        nadi = {
          url = "path:${self}";
          inputs.nixpkgs.follows = "nixpkgs";
          inputs.veyra.follows = "veyra";
        };
      };

      outputs = { nixpkgs, nadi, ... }: {
        nixosConfigurations.nadi-sysd-test = nixpkgs.lib.nixosSystem {
          system = "x86_64-linux";
          modules = [
            "${nixpkgsPath}/nixos/modules/virtualisation/qemu-vm.nix"
            "${nixpkgsPath}/nixos/lib/testing/nixos-test-base.nix"
            nadi.nixosModules.nadi-os
            ./vm-base.nix
            ./custom.nix
            {
              virtualisation.writableStore = true;
              nadi.managedStateFile = ./state.json;
            }
          ];
        };
      };
    }
  '';
in
pkgs.testers.runNixOSTest {
  name = "nadi-vm-sysd";

  nodes.machine = { config, lib, ... }: {
    imports = [
      self.nixosModules.nadi-os
      guestBaseNix
    ];

    networking.hostName = lib.mkForce "nadi-sysd-test";

    virtualisation = {
      memorySize = 4096;
      diskSize = 4096;
      cores = 4;
      graphics = false;
      writableStore = true;
    };

    system.extraDependencies = [
      baselinePrebuilt
      targetPrebuilt
      nixpkgsPath
      m3shapesPath
      veyraPath
      self
      pkgs.xwayland
      pkgs.stdenv
      pkgs.stdenvNoCC
      pkgs.bashInteractive
      pkgs.coreutils
      pkgs.perl
      pkgs.jq
      pkgs.python3
      pkgs.lndir
      pkgs.desktop-file-utils
      pkgs.shared-mime-info
      pkgs.texinfo
      pkgs.dbus
      pkgs.libxslt
      pkgs.docbook-xsl-nons
      pkgs.makeShellWrapper
      pkgs.dieHook
      pkgs.gnused
    ] ++ config.system.checks;
  };

  testScript = ''
    import json

    machine.start()
    machine.wait_for_unit("multi-user.target")
    machine.wait_for_unit("nadi-sysd.service")
    machine.wait_for_unit("polkit.service")

    # 1. Verify D-Bus service & nadi-ctl read queries
    status_out = machine.succeed("nadi-ctl status --json")
    print(f"Initial status => {status_out}")

    # 2. Populate /etc/nadi flake, verify custom-template.nix, then test override custom.nix
    machine.succeed("mkdir -p /etc/nadi")
    machine.copy_from_host("${guestBaseNix}", "/etc/nadi/vm-base.nix")
    machine.copy_from_host("${guestFlakeNix}", "/etc/nadi/flake.nix")
    machine.copy_from_host("${templateCustomNix}", "/etc/nadi/custom.nix")
    machine.copy_from_host("${initialStateJson}", "/etc/nadi/state.json")
    machine.succeed("chmod 0644 /etc/nadi/state.json /etc/nadi/custom.nix /etc/nadi/flake.nix /etc/nadi/vm-base.nix")
    machine.succeed("nix flake lock --offline /etc/nadi")

    # Verify the starter custom-template.nix evaluates cleanly and introduces zero override locks
    tmpl_overrides = json.loads(machine.succeed("nadi-ctl overrides --json"))
    assert tmpl_overrides == [], f"expected 0 overrides from custom-template.nix, got: {tmpl_overrides}"
    machine.succeed("nix eval --offline --raw /etc/nadi#nixosConfigurations.nadi-sysd-test.config.system.build.toplevel.drvPath")

    # Switch to guestCustomNix to test explicit custom.nix override rejection
    machine.copy_from_host("${guestCustomNix}", "/etc/nadi/custom.nix")
    machine.succeed("chmod 0644 /etc/nadi/custom.nix")

    # Establish baseline Generation 1 in /nix/var/nix/profiles/system
    machine.succeed("nixos-rebuild switch --flake /etc/nadi#nadi-sysd-test --offline")
    gens_before = json.loads(machine.succeed("nadi-ctl generations --json"))
    print(f"Baseline generations => {gens_before}")
    assert len(gens_before) >= 1, f"expected >= 1 generation, got: {gens_before}"
    gen1_id = next(g["id"] for g in gens_before if g["active"])
    assert "LANG=zh_CN.UTF-8" in machine.succeed("cat /etc/locale.conf")
    machine.fail("command -v Xwayland")

    # 3. Verify custom.nix override detection & protection
    overrides = json.loads(machine.succeed("nadi-ctl overrides --json"))
    print(f"Detected overrides => {overrides}")
    assert any(o["key"] == "hostName" for o in overrides), f"expected hostName override, got: {overrides}"
    rc_ov, out_ov = machine.execute("su -s /bin/sh nadi -c 'nadi-ctl set hostName other-host --wait'")
    assert rc_ov != 0, f"expected overridden hostName mutation to fail, got rc=0: {out_ov}"

    # 4. Verify invalid schema patch is rejected without mutating state.json
    state_before = machine.succeed("cat /etc/nadi/state.json")
    rc_bad, _ = machine.execute("su -s /bin/sh nadi -c 'nadi-ctl set locale \"bad;rm -rf /\" --wait'")
    assert rc_bad != 0, "expected invalid locale patch to fail"
    assert machine.succeed("cat /etc/nadi/state.json") == state_before

    # 5. Apply real declarative OS mutation as non-root wheel user via Polkit + offline nixos-rebuild switch
    apply_out = machine.succeed(
        "su -s /bin/sh nadi -c 'nadi-ctl apply \"{\\\"locale\\\":\\\"en_US.UTF-8\\\",\\\"xwaylandEnable\\\":true}\" --mode switch --wait'"
    )
    print(f"Apply transaction result => {apply_out}")
    apply_job = json.loads(machine.succeed("nadi-ctl status --json"))
    assert apply_job["job_id"] >= 1, f"expected job_id >= 1, got {apply_job}"
    assert apply_job["progress_percent"] == 100, f"expected 100% progress, got {apply_job}"
    assert apply_job["stage"] == "done", f"expected stage 'done', got {apply_job}"

    gens_after = json.loads(machine.succeed("nadi-ctl generations --json"))
    print(f"Generations after apply => {gens_after}")
    gen2_id = next(g["id"] for g in gens_after if g["active"])
    assert gen2_id > gen1_id, f"expected new active generation > {gen1_id}, got {gen2_id}"
    assert "LANG=en_US.UTF-8" in machine.succeed("cat /etc/locale.conf")
    machine.succeed("command -v Xwayland")

    # 5b. Switch to Malaysia Chinese regional preset locale (zh_SG.UTF-8) offline
    machine.succeed(
        "su -s /bin/sh nadi -c 'nadi-ctl apply \"{\\\"locale\\\":\\\"zh_SG.UTF-8\\\"}\" --mode switch --wait'"
    )
    apply_my_job = json.loads(machine.succeed("nadi-ctl status --json"))
    assert apply_my_job["progress_percent"] == 100, f"expected 100% progress, got {apply_my_job}"
    assert apply_my_job["stage"] == "done", f"expected stage 'done', got {apply_my_job}"
    assert "LANG=zh_SG.UTF-8" in machine.succeed("cat /etc/locale.conf")

    # 6. Verify 1-click rollback back to baseline generation (gen1_id)
    rb_out = machine.succeed(f"su -s /bin/sh nadi -c 'nadi-ctl rollback {gen1_id} --wait'")
    print(f"Rollback result => {rb_out}")
    gens_rb = json.loads(machine.succeed("nadi-ctl generations --json"))
    active_after_rb = next(g["id"] for g in gens_rb if g["active"])
    assert active_after_rb == gen1_id, f"expected active gen {gen1_id} after rollback, got {active_after_rb}"
    assert "LANG=zh_CN.UTF-8" in machine.succeed("cat /etc/locale.conf")
    machine.fail("command -v Xwayland")

    # 7. Verify D-Bus-activated org.freedesktop.timedate1 SetTimezone as wheel user nadi
    machine.succeed(
        "su -s /bin/sh nadi -c 'busctl call org.freedesktop.timedate1 /org/freedesktop/timedate1 org.freedesktop.timedate1 SetTimezone sb Asia/Shanghai true'"
    )
    tz_prop = machine.succeed(
        "busctl get-property org.freedesktop.timedate1 /org/freedesktop/timedate1 org.freedesktop.timedate1 Timezone"
    ).strip()
    assert "Asia/Shanghai" in tz_prop, f"expected Asia/Shanghai in timedate1 Timezone, got: {tz_prop}"
    assert machine.succeed("readlink -f /etc/localtime").strip().endswith("Asia/Shanghai")
  '';
}
