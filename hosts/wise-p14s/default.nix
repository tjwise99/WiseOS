# ThinkPad P14s Gen 3 (AMD). Its nixos-hardware profile and disko are added in
# flake.nix; `just install-host wise-p14s root@<address>` installs it.
{
  imports = [
    ../common.nix
    ./hardware-configuration.nix
    ./disk.nix
  ];

  networking.hostName = "wise-p14s";
}
