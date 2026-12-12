# ThinkPad P14s Gen 3 (AMD). Its nixos-hardware profile and disko are added in
# flake.nix; `just install-host wise-p14s root@<address>` installs it.
{
  imports = [
    ../common.nix
    ./hardware-configuration.nix
    ./disk.nix
  ];

  networking.hostName = "wise-p14s";

  # Battery longevity: charge only when below 75% and stop at 80%, set in the
  # firmware once the battery appears. The end is written first so it never
  # falls below the start. For a full charge before a trip, write 100 to
  # charge_control_end_threshold by hand; the next boot restores 80. Not on
  # wise-laptop: the E15's firmware does not hold the values it is given.
  services.udev.extraRules = ''
    SUBSYSTEM=="power_supply", KERNEL=="BAT0", ACTION=="add", ATTR{charge_control_end_threshold}="80", ATTR{charge_control_start_threshold}="75"
  '';
}
