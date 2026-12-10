# Stands in until the install: `just install-host` overwrites this file with
# what `nixos-generate-config --no-filesystems` reports on the machine. The
# kernel modules below are the usual set for this model; the generated file is
# authoritative. Filesystems and swap come from disk.nix, never from here.
{ config, lib, modulesPath, ... }:

{
  imports = [ (modulesPath + "/installer/scan/not-detected.nix") ];

  boot.initrd.availableKernelModules = [ "nvme" "xhci_pci" "thunderbolt" "usb_storage" "sd_mod" ];
  boot.kernelModules = [ "kvm-amd" ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.amd.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
