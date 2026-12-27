# ThinkPad P14s Gen 3 (AMD). Its nixos-hardware profile and disko are added in
# flake.nix; `just install-host wise-p14s root@<address>` installs it.
{
  imports = [
    ../common.nix
    ./hardware-configuration.nix
    ./disk.nix
  ];

  networking.hostName = "wise-p14s";

  # Synaptics 06cb:00f9 reader. Enabling fprintd adds a fingerprint step ahead
  # of the password to every PAM service; the password still works once the
  # fingerprint step times out or fails. Enroll with `fprintd-enroll`.
  services.fprintd.enable = true;

  # hyprlock reads the finger itself over fprintd's D-Bus API, in parallel with
  # the password field, so its PAM stack takes the password only.
  security.pam.services.hyprlock.fprintAuth = false;

  # The greeter takes the password only: it is what unlocks gnome-keyring at
  # login, which a fingerprint cannot.
  security.pam.services.greetd.fprintAuth = false;

  # Disabled, so the battery charges to 100%: a capacity calibration needs the
  # full range. Uncomment to hold it between 75% and 80% for longevity. The
  # firmware keeps the last thresholds written, so disabling this on a machine
  # that ran it also takes writing 100 to charge_control_end_threshold and 0 to
  # charge_control_start_threshold by hand.
  #
  # thinkpad_acpi adds the threshold files after the battery's udev add event,
  # so a udev rule writes before they exist; this waits for them and fails
  # visibly if they never appear. The end is written first so it never falls
  # below the start.
  # systemd.services.battery-charge-limit = {
  #   description = "Hold the battery between 75% and 80%";
  #   wantedBy = [ "multi-user.target" ];
  #   # Skipped where the firmware declares no battery (a desktop, a VM). The
  #   # ACPI device exists from the kernel's own scan; BAT0 waits on a module.
  #   unitConfig.ConditionPathExistsGlob = "/sys/bus/acpi/devices/PNP0C0A:*";
  #   serviceConfig = {
  #     Type = "oneshot";
  #     RemainAfterExit = true;
  #   };
  #   script = ''
  #     bat=/sys/class/power_supply/BAT0
  #     for _ in $(seq 30); do
  #       [ -e "$bat/charge_control_end_threshold" ] && break
  #       sleep 1
  #     done
  #     [ -e "$bat/charge_control_end_threshold" ] || { echo "thinkpad_acpi never added $bat/charge_control_* within 30 s" >&2; exit 1; }
  #     echo 80 > "$bat/charge_control_end_threshold"
  #     echo 75 > "$bat/charge_control_start_threshold"
  #   '';
  # };
}
