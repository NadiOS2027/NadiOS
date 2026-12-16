# ==============================================================================
# Nadi OS — /etc/nadi/custom.nix 声明式系统扩展配置框架
# Declarative System Extension Framework for Nadi OS
# ==============================================================================
#
# 使用方法 / Usage:
#   1. 按需取消对应选项前的 `#` 注释，并填写需要的软件包或配置。
#   2. 应用生效 / Apply changes:
#      - 图形界面: 点击电源菜单中的「更新系统代」按钮 (via nadi-sysd)
#      - 命令行:   sudo nixos-rebuild switch --flake /etc/nadi#nadi
#      - 离线模式: sudo nixos-rebuild switch --flake /etc/nadi#nadi --offline
#   3. 优先级说明 / Precedence:
#      此文件优先级高于 /etc/nadi/state.json（设置界面托管项）。
#      仅当下方最末节「显式覆盖托管项」被取消注释时，才会接管对应的 GUI 开关。
# ==============================================================================

{ config, lib, pkgs, ... }:

{
  # ----------------------------------------------------------------------------
  # 1. 软件源策略 / Nixpkgs Policy
  # ----------------------------------------------------------------------------
  # 允许闭源/非自由协议软件（如 VS Code、Steam、部分闭源驱动与固件）
  # nixpkgs.config.allowUnfree = true;

  # ----------------------------------------------------------------------------
  # 2. 声明式系统软件包 / Declarative System Packages
  # ----------------------------------------------------------------------------
  # 将需要全局安装且可随配置 100% 声明式恢复的 CLI/开发工具加入此处。
  # （日常图形桌面软件也可直接通过 `flatpak install flathub <AppID>` 或如意玲珑 `ll-cli install <AppID>` 安装。）
  environment.systemPackages = with pkgs; [
    # --- 常用命令行与诊断工具 / CLI & Diagnostics ---
    # htop
    # btop
    # ripgrep
    # fd
    # tree
    # jq
    # curl
    # wget
    # unzip
    # p7zip
    # fastfetch

    # --- 开发、构建与编程语言工具链 / Development & Toolchains ---
    # gcc
    # cmake
    # ninja
    # pkg-config
    # python3
    # nodejs
    # rustup
    # go
    # vscode # 需要同时取消上方 allowUnfree = true 的注释
  ];

  # ----------------------------------------------------------------------------
  # 3. 系统程序与 Shell 环境 / Programs & Shell Environment
  # ----------------------------------------------------------------------------
  # programs.zsh.enable = true;
  # programs.direnv.enable = true;
  # programs.steam.enable = true; # 需要同时开启 allowUnfree = true

  # environment.variables = {
  #   EDITOR = "vim";
  # };

  # ----------------------------------------------------------------------------
  # 4. 系统服务与容器虚拟化 / Services & Virtualisation
  # ----------------------------------------------------------------------------
  # services.openssh = {
  #   enable = true;
  #   settings = {
  #     PasswordAuthentication = false;
  #     PermitRootLogin = "no";
  #   };
  # };

  # Docker 容器（同时需将用户加入 "docker" 组：users.users.<name>.extraGroups = [ "docker" ];）
  # virtualisation.docker.enable = true;

  # Libvirt / QEMU 虚拟机
  # virtualisation.libvirtd.enable = true;
  # programs.virt-manager.enable = true;

  # 打印服务 / CUPS Printing
  # services.printing.enable = true;

  # ----------------------------------------------------------------------------
  # 5. 网络、防火墙与代理 / Networking, Firewall & Proxy
  # ----------------------------------------------------------------------------
  # networking.firewall.allowedTCPPorts = [ 22 8080 ];
  # networking.firewall.allowedUDPPorts = [ ];

  # 全局系统代理（如需）
  # networking.proxy.default = "http://127.0.0.1:7890";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # ----------------------------------------------------------------------------
  # 6. 字体扩展 / Extra Fonts
  # ----------------------------------------------------------------------------
  # fonts.packages = with pkgs; [
  #   noto-fonts-cjk-serif
  #   jetbrains-mono
  # ];

  # ----------------------------------------------------------------------------
  # 7. 内核、硬件与外设调优 / Kernel & Hardware Tuning
  # ----------------------------------------------------------------------------
  # boot.kernelParams = [ "mem_sleep_default=deep" ];
  # boot.extraModprobeConfig = ''
  #   options snd-hda-intel power_save=0
  # '';
  # hardware.bluetooth.settings.General.Experimental = true;

  # ----------------------------------------------------------------------------
  # 8. 定时垃圾回收与 Nix 存储优化 / Nix Store Maintenance
  # ----------------------------------------------------------------------------
  # nix.gc = {
  #   automatic = true;
  #   dates = "weekly";
  #   options = "--delete-older-than 14d";
  # };
  # nix.settings.auto-optimise-store = true;

  # ----------------------------------------------------------------------------
  # 9. 高级：显式覆盖 Nadi 托管选项 / Managed Option Overrides
  # ----------------------------------------------------------------------------
  # 注意：一旦取消以下任一配置项的注释，nadi-sysd 与“设置 → 系统”界面
  #       将把该项标记为“由 custom.nix 锁定”，并拒绝通过 GUI 修改同一选项。
  #
  # networking.hostName = "my-nadi";
  # i18n.defaultLocale = "en_US.UTF-8";
  # nadi.hardware.nvidia.enable = true;
  # nadi.hardware.nvidia.open = true;
  # nadi.flatpak.enable = true;
  # nadi.linyaps.enable = true;
  # nadi.xwayland.enable = true;
  # nadi.greeter.mode = "greetd-handoff";
  # nadi.greeter.defaultUser = "your-user";
}
