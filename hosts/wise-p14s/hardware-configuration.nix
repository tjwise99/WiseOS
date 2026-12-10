# Stands in until the install: docs/install.md replaces this file with the one
# `nixos-generate-config` writes on the machine, reduced from by-uuid to these
# same labels (nixos, BOOT, home, swap). The kernel modules below are the usual
# set for this model; the generated file is authoritative.
#
# `nixos-rebuild build-vm` overrides fileSystems and swapDevices with
# mkVMOverride, so the devices named here are ignored in a VM and only the
# platform and kernel modules carry through.
{ config, lib, modulesPath, ... }:

{
  imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];

  boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" "thunderbolt" "usb_storage" "sd_mod" ];
  boot.kernelModules = [ "kvm-amd" ];

  fileSystems."/" = {
    device = "/dev/disk/by-label/nixos";
    fsType = "ext4";
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-label/BOOT";
    fsType = "vfat";
    options = [ "fmask=0077" "dmask=0077" ];
  };

  fileSystems."/home" = {
    device = "/dev/disk/by-label/home";
    fsType = "ext4";
  };

  swapDevices = [ { device = "/dev/disk/by-label/swap"; } ];

  # Set here rather than as a `system` argument to nixosSystem — one or the
  # other, never both.
  nixpkgs.hostPlatform = "x86_64-linux";

  hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
