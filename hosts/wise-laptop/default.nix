# ThinkPad E15 (Intel), the first laptop.
{
  imports = [
    ../common.nix
    ./hardware-configuration.nix
  ];

  networking.hostName = "wise-laptop";

  # The touchpad hardware is faulty; a Bluetooth mouse stands in for it.
  # Matches the touchpad class only, so the TrackPoint and its buttons stay live.
  services.libinput.touchpad.sendEventsMode = "disabled";
}
