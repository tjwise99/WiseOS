# The system both laptops share. Each host's own default.nix imports this and
# adds its hardware file, its hostname and whatever only that machine needs.

{ config, pkgs, lib, ... }:

let
  # The desktop's GTK look, which the greeter and the session's dconf both read.
  look = {
    theme = "Adwaita-dark";
    cursor = "Adwaita";
    cursorSize = 24;
  };
  greeterWallpaper = "/var/lib/greeter-wallpaper/wallpaper.png";

  # theme.sh's gtk source reads the active GTK theme through gi, which needs the
  # bindings and the introspection typelibs for everything it imports. Wrapped
  # rather than exported into the session: the typelibs live in each library's
  # `out` output, and environment.systemPackages installs the default one —
  # which for pango and glib is `bin` and carries none. A GI_TYPELIB_PATH
  # pointing at the system profile therefore finds Gtk and not Pango, and
  # from_gtk fails on an override assertion rather than on anything legible.
  gtkPython = pkgs.symlinkJoin {
    name = "python3-gtk";
    paths = [ (pkgs.python3.withPackages (ps: [ ps.pygobject3 ])) ];
    nativeBuildInputs = [ pkgs.makeWrapper ];
    postBuild = ''
      wrapProgram $out/bin/python3 --prefix GI_TYPELIB_PATH : \
        "${lib.makeSearchPathOutput "out" "lib/girepository-1.0" [
          pkgs.gtk3
          pkgs.glib
          pkgs.pango
          pkgs.at-spi2-core
          pkgs.gdk-pixbuf
          pkgs.harfbuzz
          pkgs.gobject-introspection
        ]}"
    '';
  };
in

{
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;

  # NixOS keeps a kernel and initrd per generation on the ESP, so an unbounded
  # list fills it and then boot breaks at the worst possible moment — during an
  # update. The smallest ESP here is 512M.
  boot.loader.systemd-boot.configurationLimit = 10;

  # Secrets encrypted at rest in secrets.yaml, decrypted at activation into
  # /run — never into the world-readable /nix/store (issue #4). The private key
  # is placed out of band, once, at install time: `just install-host` copies it
  # to the keyFile path below before nixos-install, so the very first boot can
  # decrypt. The same admin key encrypts the repo from ~/.config/sops/age.
  sops = {
    defaultSopsFile = ./secrets.yaml;
    age.keyFile = "/var/lib/sops-nix/key.txt";

    # neededForUsers decrypts this one *before* users are created, into
    # /run/secrets-for-users — the only phase early enough for hashedPasswordFile
    # to read it. The VM does not carry this secret at all (see vmVariant): it
    # could, over a stage-1 9p share of the host key, but that would pin this
    # public config to one host's key path for a one-time check. The path is
    # proven instead during the metal install, which `just install-host` checks
    # before it reboots.
    secrets.wise_password_hash.neededForUsers = true;
  };

  # iwd owns wlan0 outright, including DHCP, so no second daemon holds the
  # radio.
  networking.wireless.iwd = {
    enable = true;
    settings = {
      General.EnableNetworkConfiguration = true;
      Network.NameResolvingService = "systemd";
    };
  };

  # useNetworkd rather than a bare systemd.network.enable: the latter leaves the
  # scripting path and its dhcpcd in place, so both would manage the same links.
  # DHCP is declared per-network below, never globally.
  networking.useNetworkd = true;
  networking.useDHCP = false;
  services.resolved.enable = true;

  # iwd owns wlan0 outside networkd and the only networkd-managed link is the
  # wired port, which is RequiredForOnline=no — so networkd never reaches an
  # "online" state and systemd-networkd-wait-online times out at 120s on every
  # boot, leaving the system degraded and every `nixos-rebuild switch` non-zero.
  # Nothing orders on network-online.target here (dotfiles-provision retries
  # instead), so there is nothing for it to gate.
  systemd.network.wait-online.enable = false;

  systemd.network.networks."20-wired" = {
    # en* rather than a PCI-slot name: covers the predictable wired names
    # without reaching wlan0, docker0 or a veth pair, and survives a NIC swap.
    matchConfig.Name = "en*";
    networkConfig.DHCP = "yes";

    # Wired wins while a cable is in; wifi takes back over on unplug, because
    # networkd withdraws this route with the carrier. Has to beat iwd's metric,
    # which is RoutePriorityOffset plus the interface index — 300 by default.
    dhcpV4Config.RouteMetric = 100;

    # This port is usually empty, so it must never gate the machine being online.
    linkConfig.RequiredForOnline = "no";
  };

  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";

  # The greeter, greetd running nwg-hello: user, session and password on one
  # form, remembering the last user and session, in the desktop's GTK look. It
  # needs a layer-shell compositor, so it runs in a bare Sway. Its background is
  # the lock screen's image, which dotfiles' theme/session.sh copies to
  # $GREETER_WALLPAPER at every login: the greeter cannot read ~, and a
  # wallpaper change reaches it without a rebuild.
  services.greetd = {
    enable = true;
    settings.default_session.command =
      let
        settings = pkgs.writeText "nwg-hello.json" (builtins.toJSON {
          session_dirs = [ "${config.services.displayManager.sessionData.desktops}/share/wayland-sessions" ];
          custom_sessions = [ ];
          gtk-theme = look.theme;
          gtk-cursor-theme = look.cursor;
          prefer-dark-theme = true;
        });
        style = pkgs.writeText "nwg-hello.css" ''
          window { background-image: url("file://${greeterWallpaper}"); background-size: cover; }
          #form-wrapper { background-color: alpha(@theme_bg_color, 0.9); }
        '';
        sway = pkgs.writeText "nwg-hello-sway" ''
          exec "${lib.getExe pkgs.nwg-hello} -c ${settings} -s ${style}; swaymsg exit"
        '';
      in
      "${lib.getExe config.programs.sway.package} --config ${sway}";
  };
  environment.sessionVariables.GREETER_WALLPAPER = greeterWallpaper;
  systemd.tmpfiles.rules = [
    "d ${dirOf greeterWallpaper} 0755 wise users -"
    "d /var/cache/nwg-hello 0755 greeter greeter -"
  ];

  # The same look for the session's GTK apps, in both places GTK reads it.
  # /etc/xdg's settings.ini reaches every GTK app, wrapped or not — including
  # theme.sh's gtk source, which renders the bar, terminal and borders from it.
  # dconf is what the settings portal reads, and so how GTK4 and libadwaita apps
  # learn to be dark; GTK3 prefers it to settings.ini where it can find the
  # schemas.
  environment.etc."xdg/gtk-3.0/settings.ini".text = ''
    [Settings]
    gtk-theme-name=${look.theme}
    gtk-cursor-theme-name=${look.cursor}
    gtk-cursor-theme-size=${toString look.cursorSize}
    gtk-application-prefer-dark-theme=1
    gtk-xft-antialias=1
    gtk-xft-hinting=1
    gtk-xft-hintstyle=hintslight
    gtk-xft-rgba=rgb
  '';
  environment.etc."xdg/gtk-4.0/settings.ini".text = ''
    [Settings]
    gtk-cursor-theme-name=${look.cursor}
    gtk-cursor-theme-size=${toString look.cursorSize}
    gtk-application-prefer-dark-theme=1
  '';
  programs.dconf.profiles.user.databases = [
    {
      settings."org/gnome/desktop/interface" = {
        gtk-theme = look.theme;
        color-scheme = "prefer-dark";
        cursor-theme = look.cursor;
        cursor-size = lib.gvariant.mkInt32 look.cursorSize;
        font-antialiasing = "rgba";
        font-hinting = "slight";
        font-rgba-order = "rgb";
      };
    }
  ];

  # Electron and Chromium apps run as native Wayland clients rather than under
  # XWayland.
  environment.sessionVariables.NIXOS_OZONE_WL = "1";

  programs.sway.enable = true;
  # The module's defaults add foot, wmenu and swaylock, which only clutter the
  # launcher; what Sway's config runs is in systemPackages below.
  programs.sway.extraPackages = [ ];
  programs.hyprlock.enable = true;
  # The hyprlock module also enables hypridle; swayidle is the idle daemon here.
  services.hypridle.enable = lib.mkForce false;

  # NixOS's session wrapper brings graphical-session.target up before Sway has
  # exported its display, so the polkit agent's first start fails; Sway's
  # sway-session.target starts it again once the display is in the environment.
  home-manager.users.wise.systemd.user.services.polkit-gnome.Install.WantedBy = [
    "sway-session.target"
  ];

  # PipeWire asks RTKit for realtime scheduling so audio does not crackle under
  # load; without the daemon it logs the refusal and runs at normal priority.
  security.rtkit.enable = true;

  # PipeWire's X11 bell module connects to XWayland at login and segfaults
  # PipeWire when that connection drops. Wayland clients ring no X bell.
  services.pipewire.extraConfig.pipewire."10-no-x11-bell"."context.properties"."module.x11.bell" =
    false;

  # Powered at boot so a trusted device reconnects without anyone opening
  # bluetui.
  hardware.bluetooth = {
    enable = true;
    powerOnBoot = true;
  };

  # Power profiles (power-saver, balanced, performance) over the CPU's EPP
  # driver and, on a ThinkPad, the firmware's platform profile. Switched by
  # hand with powerprofilesctl or the bar; an active session needs no password.
  services.power-profiles-daemon.enable = true;

  # Firmware updates from the vendor through LVFS (`fwupdmgr update`), which
  # covers ThinkPad BIOS and embedded-controller releases without Windows.
  services.fwupd.enable = true;

  # enable a gnome-keyring so we have a manager for that
  services.gnome.gnome-keyring.enable = true;
  security.pam.services.greetd.enableGnomeKeyring = true;

  programs.zsh.enable = true;

  # nix-ld runs foreign FHS-linked binaries by supplying an ELF loader plus a
  # library search path. Its default path omits the GUI stack, so a downloaded
  # Playwright/Puppeteer Chromium fails at launch on `libglib-2.0.so.0`. These
  # are chrome-headless-shell's runtime shared libraries, so `just render-install`
  # in WiseKiosk (a prebuilt Chromium, not a nix one) resolves them here.
  programs.nix-ld.enable = true;
  programs.nix-ld.libraries = with pkgs; [
    glib
    nss
    nspr
    at-spi2-atk
    at-spi2-core
    cups
    dbus
    libdrm
    gtk3
    pango
    cairo
    expat
    libxkbcommon
    libgbm
    mesa
    libGL
    alsa-lib
    xorg.libX11
    xorg.libXcomposite
    xorg.libXdamage
    xorg.libXext
    xorg.libXfixes
    xorg.libXrandr
    xorg.libxcb
    xorg.libXrender
    xorg.libXtst
    xorg.libXi
    xorg.libXScrnSaver
    xorg.libxshmfence
  ];

  # Rootful docker for local container builds. The `docker` group on the wise
  # user grants socket access without sudo.
  virtualisation.docker.enable = true;

  # Build cache and superseded images are never reclaimed by docker itself.
  # --all also takes every image no container uses, and stopped containers go
  # with them; named volumes are kept.
  virtualisation.docker.autoPrune = {
    enable = true;
    flags = [ "--all" ];
  };

  users.users.wise = {
    isNormalUser = true;
    description = "Wise";
    extraGroups = [ "wheel" "video" "audio" "docker" ];
    shell = pkgs.zsh;

    # Pinned rather than left to allocation, so a /home partition kept across a
    # reinstall stays owned by this account. NixOS's first normal user lands on
    # 1000 anyway; this declares it instead of relying on that.
    uid = 1000;

    # The real login password on metal, decrypted from secrets.yaml. Guarded by
    # mkIf on the secret's presence rather than referenced directly: the VM
    # drops the secret (see vmVariant) and seeds initialPassword instead. mkIf
    # is lazy on its body when false, so the reference is never forced there — a
    # plain reference would be, because the module system discharges every
    # definition's value before priorities are applied.
    hashedPasswordFile =
      lib.mkIf (config.sops.secrets ? wise_password_hash)
        config.sops.secrets.wise_password_hash.path;
  };

  # root shares wise's password, so a console login still works when wise is
  # locked out. Like wise's, it is written when the account is created — at
  # install — and the same mkIf drops it in the VM.
  users.users.root.hashedPasswordFile =
    lib.mkIf (config.sops.secrets ? wise_password_hash)
      config.sops.secrets.wise_password_hash.path;

  fonts.packages = with pkgs; [
    nerd-fonts.jetbrains-mono   # waybar's glyphs and alacritty both name it
    dejavu_fonts
    noto-fonts
    noto-fonts-color-emoji
  ];

  # The dotfiles-managed Python is mise's prebuilt interpreter, not a Nix one, so
  # its OpenSSL carries the upstream-default trust path — /etc/ssl/cert.pem —
  # which NixOS does not create (it ships /etc/ssl/certs/ca-certificates.crt
  # instead). With no SSL_CERT_FILE exported either, that Python falls back to the
  # missing default and every TLS verify dies with CERTIFICATE_VERIFY_FAILED,
  # while Nix-wrapped tools like curl are unaffected. Point the compiled-in
  # default at the bundle NixOS already generates. A file rather than an
  # SSL_CERT_FILE session variable so it also reaches non-login shells and system
  # services (dotfiles-provision below), which the session-variable path misses.
  environment.etc."ssl/cert.pem".source =
    config.environment.etc."ssl/certs/ca-certificates.crt".source;

  environment.systemPackages = with pkgs; [
    git
    vim
    vscode.fhs
    
    # Required by dotfiles' ./install. dotbot runs shell: steps with $SHELL,
    # and NixOS's /etc/zshenv sources /etc/set-environment, which assigns PATH
    # rather than extending it — so the unit's own `path` is discarded as soon
    # as a shell step runs. Only what is declared here survives that.
    gtkPython
    gnumake
    gcc
    gnutar
    gzip
    unzip
    curl

    # Desktop — derived from the exec targets in dotfiles/sway/config
    alacritty
    waybar
    swayidle
    grim
    rofi
    dunst
    slurp
    wl-clipboard
    pavucontrol
    brightnessctl
    playerctl
    pywal
    batsignal
    impala
    bluetui
    brave
    discord
    opencloud-desktop
    libnotify
    pulseaudio
    adwaita-icon-theme  # the cursor `look` names
    gnome-themes-extra  # the GTK theme `look` names
  ];

  # First-boot provisioning: clone the dotfiles repo and run its installer once.
  #
  # Not a home.activation step — that runs inside home-manager-wise.service,
  # which has TimeoutStartSec=5m, and the install builds gh-review with cargo.
  systemd.services.dotfiles-provision = {
    description = "Clone dotfiles and run its installer, once";
    wantedBy = [ "multi-user.target" ];
    after = [ "nix-daemon.socket" ];

    path = with pkgs; [ bash python3 git openssh curl unzip gnutar gzip gnumake gcc coreutils ];

    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
      User = "wise";
      TimeoutStartSec = "infinity";
    };

    script = ''
      set -uo pipefail
      cd "$HOME"

      # Deliberately not ordered on network-online.target: iwd owns wlan0
      # outside networkd and the wired link is RequiredForOnline=no, so nothing
      # is left for systemd-networkd-wait-online to wait for and it times out
      # instead of returning, which is why it is disabled above. Retrying is
      # what actually works here.
      if [ ! -d dotfiles/.git ]; then
        for attempt in 1 2 3 4 5 6; do
          git clone https://github.com/tjwise99/dotfiles.git dotfiles && break
          echo "clone failed (attempt $attempt) — retrying in 15s"
          sleep 15
        done
      fi
      [ -d dotfiles/.git ] || { echo "no network — run ./install by hand"; exit 1; }

      if [ ! -e "$HOME/.dotfiles-provisioned" ]; then
        cd dotfiles && ./install && touch "$HOME/.dotfiles-provisioned"
      fi
    '';
  };

  # VM-only. Applied when building system.build.vm, ignored on real hardware,
  # so it can live here permanently rather than being a branch to remember.
  virtualisation.vmVariant = {
    # The VM does not carry the password secret. It could — QEMU shares are
    # stage-1 mounts, so a 9p share of the host age key would reach
    # sops-install-secrets — but wiring a host filesystem path into this public
    # config to prove the path once is not worth it; the metal install proves it
    # on real hardware, before its reboot. So drop the secret and seed the
    # account the old way: the VM is for the desktop and theme pipeline,
    # autologin needs no password, and with no secrets left sops-nix installs
    # nothing and needs no key, so the VM boots clean. The metal
    # hashedPasswordFile is dropped by its mkIf once the secret is gone.
    sops.secrets = lib.mkForce { };
    users.users.wise.initialPassword = "changeme";

    # The default is 1 core and 1024M. Compiling the Go and Rust toolchains in
    # that is slow at best, and low memory is a good candidate for the failure
    # you just hit — Go's runtime reports allocation and thread-creation
    # failures in ways that read like concurrency bugs.
    virtualisation.memorySize = 4096;
    virtualisation.cores = 4;
    virtualisation.diskSize = 20480;
    virtualisation.qemu.options = [ "-vga qxl" ];

    # SSH from the host, so the VM is usable from a real terminal: copy/paste,
    # scrollback, and reading a journal without retyping it.
    services.openssh.enable = true;
    virtualisation.forwardPorts = [
      { from = "host"; host.port = 2222; guest.port = 22; }
    ];

    # Log straight into Sway. Without a session nothing execs theme/session.sh, so
    # the whole theme pipeline — the part with no equivalent on the metal path
    # yet — cannot be exercised here at all.
    services.greetd.settings.initial_session = {
      user = "wise";
      command = "sway";
    };

    # The laptop's own key, so the forwarded port is reachable without a tty to
    # type initialPassword into. That is what makes the VM scriptable.
    users.users.wise.openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIApZ86+DW+jVdB2ybqMxM3GwfacbqO07r8Q17z0w9JSc tjwise99@wise-laptop"
    ];
  };

  nix.settings.experimental-features = [ "nix-command" "flakes" ];

  # configurationLimit trims only the boot menu; every system generation and its
  # closure stays in the store until something deletes the generation. 14 days
  # still covers a rollback across a bad update. A `result` symlink in a working
  # tree is a GC root of its own and outlives this.
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };

  # Hard-links identical files across store paths. A timer rather than
  # auto-optimise-store, which pays the cost inside every build.
  nix.optimise.automatic = true;

  # systemd's default ceiling is 10% of the filesystem, up to 4G. A crashing
  # test run dumps on every invocation, so the default is reached in days.
  systemd.coredump.settings.Coredump.MaxUse = "1G";

  # The release whose defaults this config was written against. Not a version
  # to bump for newness — changing it opts into changed stateful defaults.
  system.stateVersion = "26.05";
}
