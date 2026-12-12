# ThinkPad P14s Gen 3 (AMD). Its nixos-hardware profile and disko are added in
# flake.nix; `just install-host wise-p14s root@<address>` installs it.
{ config, ... }:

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

  # The lock screen runs PAM only on Enter and shows no PAM messages, so a
  # fingerprint-first stack sat on a typed password waiting for an unseen
  # finger. The password goes first: a typed one unlocks at once, and Enter on
  # an empty field falls through to the finger.
  security.pam.services.i3lock.rules.auth.fprintd.order =
    config.security.pam.services.i3lock.rules.auth.unix.order + 10;
  security.pam.services.i3lock-color.rules.auth.fprintd.order =
    config.security.pam.services.i3lock-color.rules.auth.unix.order + 10;

  # hyprlock reads the finger itself over fprintd's D-Bus API, in parallel with
  # the password field, so its PAM stack takes the password only.
  security.pam.services.hyprlock.fprintAuth = false;

  # Battery longevity: charge only when below 75% and stop at 80%, held by the
  # firmware. thinkpad_acpi adds the threshold files after the battery's udev
  # add event, so a udev rule writes before they exist; this waits for them and
  # fails visibly if they never appear. The end is written first so it never
  # falls below the start. For a full charge before a trip, write 100 to
  # charge_control_end_threshold by hand; the next boot, or restarting this
  # unit, restores 80. Not on wise-laptop: the E15's firmware does not hold
  # the values it is given.
  systemd.services.battery-charge-limit = {
    description = "Hold the battery between 75% and 80%";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      bat=/sys/class/power_supply/BAT0
      for _ in $(seq 30); do
        [ -e "$bat/charge_control_end_threshold" ] && break
        sleep 1
      done
      [ -e "$bat/charge_control_end_threshold" ] || { echo "thinkpad_acpi never added $bat/charge_control_* within 30 s" >&2; exit 1; }
      echo 80 > "$bat/charge_control_end_threshold"
      echo 75 > "$bat/charge_control_start_threshold"
    '';
  };
}
