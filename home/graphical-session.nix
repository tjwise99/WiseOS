{ config, lib, pkgs, ... }:

# The desktop: packages, links and session services for a machine with a screen.
# The links are whole directories so a new script dropped into one is picked up
# without touching this file, except a directory that also holds user data, which is linked per
# file so the data stays out of the dotfiles repo. The cost of a whole-directory
# link is that generated output lands in the dotfiles checkout too, which its
# .gitignore and theme/README.md cover.

let
  inherit (config.lib.dotfiles) link;

  # Display-bound programs wait for sway-session.target: NixOS brings
  # graphical-session.target up before Sway has exported its display, and
  # sway-session.target starts once it has. Programs that need only D-Bus
  # (poweralertd, network-notify) bind to graphical-session.target. Both end at
  # logout, so PartOf stops each unit with its target.
  inSession = target: {
    Unit = {
      PartOf = [ target ];
      After = [ target ];
    };
    Install.WantedBy = [ target ];
  };
  onSway = inSession "sway-session.target";
  onGraphical = inSession "graphical-session.target";

  # AirPods send their battery only over Apple's AAP protocol, never over HFP,
  # so BlueZ and UPower see none. This daemon reads AAP and registers the lower
  # bud's level with BlueZ as a battery provider. Pinned to an audited commit.
  airpods-battery = pkgs.buildGoModule {
    pname = "airpods-battery";
    version = "0-unstable-2026-09-04";
    src = pkgs.fetchFromGitHub {
      owner = "AlwxSin";
      repo = "airpods-battery";
      rev = "c29f235e6dd45be208e6f850bb7fd8f40b3b6f10";
      hash = "sha256-mY3NL6ptySsvPPxhqpiQu66+voxxbEWGUWmD5JD+YzI=";
    };
    vendorHash = "sha256-Ac63bZlBvCrhS7b8mk7aJdApI8UGtJxnZG35L37roGY=";
    meta.mainProgram = "airpods-battery";
  };
in

{
  home.packages = with pkgs; [
    vscode.fhs
    brave
    discord
    opencloud-desktop

    # Desktop — run by sway/config's keybinds, the bar's clicks and the theme
    # templates; waybar, swayidle and swaync also by the units below
    alacritty
    waybar
    swayidle
    hyprlock
    grim
    rofi
    swaynotificationcenter
    slurp
    wl-clipboard
    wiremix
    calcure
    brightnessctl
    playerctl
    impala
    bluetui
    libnotify
    pulseaudio
  ];

  xdg.configFile = {
    "theme".source = link "theme";
    "sway".source = link "sway";
    "hypr".source = link "hypr";
    # One file, not the directory: calcure keeps events.csv and tasks.csv beside it, and those stay out of the public dotfiles repo.
    "calcure/config.ini".source = link "calcure/config.ini";
  };

  # The polkit agent (pkexec): polkit-gnome shows PAM's prompts, which is the
  # fingerprint on a host with a reader and the password elsewhere.
  services.polkit-gnome.enable = true;

  # Mounts removable drives under /run/media when they are plugged in. The tray
  # icon is off because it requires a tray.target, which this session lacks.
  services.udiskie = {
    enable = true;
    tray = "never";
  };

  # Session programs are plain user services, so systemd is the one supervisor.
  # Each program's behaviour stays in its own linked config file.
  systemd.user.services = {
    # Renders the themed configs the bar and the other programs read, so it
    # runs before the bar starts. Re-theme with `systemctl --user restart theme`. GREETER_WALLPAPER is set on this unit
    # in hosts/common.nix.
    theme = lib.recursiveUpdate onSway {
      Unit = {
        Description = "Render the theme's configs and copy the greeter wallpaper";
        Before = [ "waybar.service" ];
      };
      Service = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${lib.getExe pkgs.python3} %h/.config/theme/render.py";
      };
    };

    # KillMode=process leaves what the bar launched (bluetui, impala) running
    # across a restart. A reload is SIGUSR2, which re-reads the rendered files.
    waybar = lib.recursiveUpdate onSway {
      Unit.Description = "Waybar";
      Service = {
        ExecStart = lib.getExe pkgs.waybar;
        ExecReload = "${lib.getExe' pkgs.coreutils "kill"} -SIGUSR2 $MAINPID";
        KillMode = "process";
        Restart = "on-failure";
      };
    };

    # KillMode=process leaves a running hyprlock up across a restart.
    swayidle = lib.recursiveUpdate onSway {
      Unit.Description = "Idle lock and screen blanking";
      Service = {
        ExecStart = "${lib.getExe pkgs.swayidle} -w -C %h/.config/sway/swayidle.conf";
        KillMode = "process";
        Restart = "on-failure";
      };
    };

    # Sway handles the lid while it runs, so the lock is up before the suspend
    # starts (sway/lid-close.sh). The inhibitor is held by a swaymsg that exits
    # when Sway shuts down, which hands the lid back to logind.
    lid-inhibit = lib.recursiveUpdate onSway {
      Unit.Description = "Hold the lid switch for sway/lid-close.sh";
      Service = {
        ExecStart = lib.concatStringsSep " " [
          (lib.getExe' pkgs.systemd "systemd-inhibit")
          "--what=handle-lid-switch"
          "--who=sway"
          "--why='lid-close.sh locks before suspending'"
          (lib.getExe' pkgs.sway "swaymsg")
          "-t subscribe '[\"shutdown\"]'"
        ];
        Restart = "on-failure";
      };
    };

    # After the bar, so its tray icon has a host.
    opencloud = lib.recursiveUpdate onSway {
      Unit = {
        Description = "OpenCloud sync client";
        After = [ "sway-session.target" "waybar.service" ];
      };
      Service = {
        ExecStart = lib.getExe' pkgs.opencloud-desktop "opencloud";
        Restart = "on-failure";
      };
    };

    # The notification daemon and its panel. Named swaync so the package's
    # D-Bus activation file (SystemdService=swaync.service) starts this unit.
    swaync = lib.recursiveUpdate onSway {
      Unit.Description = "Notification daemon and panel";
      Service = {
        Type = "dbus";
        BusName = "org.freedesktop.Notifications";
        ExecStart = lib.getExe' pkgs.swaynotificationcenter "swaync";
        ExecReload = "${lib.getExe' pkgs.swaynotificationcenter "swaync-client"} --reload-config --reload-css";
        Restart = "on-failure";
      };
    };

    # Power alerts from UPower: the battery's charging state and the low and
    # critical levels hosts/common.nix sets. It addresses the notifier by its
    # bus name on every message, so a notifier restart cannot strand it. -s
    # skips the round of current-state notifications at login. The AC adapter
    # is ignored because every plug or unplug also changes the battery's state,
    # which carries the level.
    poweralertd = lib.recursiveUpdate onGraphical {
      Unit.Description = "Power alert notifications";
      Service = {
        ExecStart = "${lib.getExe pkgs.poweralertd} -s -i \"line power\"";
        Restart = "on-failure";
      };
    };

    # AirPods battery into BlueZ, so bluetui shows it and poweralertd warns on
    # it like any other device. Confined to D-Bus and Bluetooth sockets; the
    # start limit stops it retrying forever when BlueZ refuses the provider.
    airpods-battery = lib.recursiveUpdate onGraphical {
      Unit = {
        Description = "AirPods battery provider for BlueZ";
        StartLimitIntervalSec = 60;
        StartLimitBurst = 5;
      };
      Service = {
        ExecStart = lib.getExe airpods-battery;
        Restart = "on-failure";
        RestartSec = 5;
        NoNewPrivileges = true;
        RestrictAddressFamilies = [ "AF_UNIX" "AF_BLUETOOTH" ];
      };
    };

    network-notify = lib.recursiveUpdate onGraphical {
      Unit.Description = "Network link notifications";
      Service = {
        ExecStart = "%h/.config/sway/network-notify.sh";
        Restart = "on-failure";
      };
    };
  };
}
