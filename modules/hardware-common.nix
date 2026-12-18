{ config, lib, pkgs, ... }:

{
  config = lib.mkIf config.nadi.enable {
    hardware.enableRedistributableFirmware = lib.mkDefault true;
    hardware.firmware = lib.mkAfter [ pkgs.sof-firmware ];
    hardware.i2c.enable = lib.mkDefault true;
    hardware.uinput.enable = lib.mkDefault true;
    services.udev.packages = lib.mkAfter [
      pkgs.ddcutil
      (pkgs.writeTextDir "lib/udev/rules.d/60-nadi-uinput.rules" ''
        KERNEL=="uinput", SUBSYSTEM=="misc", OPTIONS+="static_node=uinput", TAG+="uaccess"
      '')
    ];
    services.udev.extraRules = lib.mkAfter ''
      SUBSYSTEM=="i2c-dev", KERNEL=="i2c-[0-9]*", TAG+="uaccess"
    '';

    boot.supportedFilesystems = lib.mkAfter [ "btrfs" "vfat" "exfat" "ext4" "ntfs" ];
    boot.initrd.availableKernelModules = lib.mkAfter [
      "xhci_pci"
      "ahci"
      "nvme"
      "usbhid"
      "usb_storage"
      "sd_mod"
      "sr_mod"
      "virtio_pci"
      "virtio_blk"
      "virtio_scsi"
    ];
    boot.kernelParams = lib.mkDefault [ "quiet" "splash" ];

    users.mutableUsers = lib.mkDefault true;
    zramSwap.enable = lib.mkDefault true;
  };
}
