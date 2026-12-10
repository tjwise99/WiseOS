# ThinkPad P14s Gen 3 (AMD). Its nixos-hardware profile is added in flake.nix.
{
  imports = [
    ../common.nix
    ./hardware-configuration.nix
  ];

  networking.hostName = "wise-p14s";
}
