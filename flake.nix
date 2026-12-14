{
  description = "WiseOS — NixOS and Home Manager configuration for the laptop";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

    # claude-code ships several times a week; the nixos-26.05 branch backports
    # it rarely and is stuck far behind. This input exists solely to float a few
    # named packages forward (see unstableOverlay below) — nothing else follows
    # it, so the eval-critical set stays wholly on 26.05. Tracks the -small
    # channel rather than full unstable: it is Hydra-built (so its packages and
    # deps are in the binary cache) but advances on a smaller gate, so it
    # carries newer builds than nixpkgs-unstable does.
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixos-unstable-small";

    # Pinned to the matching release branch, and made to follow nixpkgs so both
    # outputs below evaluate against one package set. A Home Manager release
    # tracks a nixpkgs release; crossing them is the usual source of eval errors.
    home-manager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Secrets encrypted at rest, decrypted into /run/secrets at activation —
    # never into the world-readable store. Follows this flake's nixpkgs for the
    # same one-package-set reason as home-manager above. Only the NixOS output
    # consumes it; the Home Manager outputs carry no secrets.
    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Per-model hardware profiles, maintained under the NixOS organisation. Its
    # own nixpkgs serves only its tests and packages, never the modules used
    # here, so it follows this flake's rather than locking a second one.
    nixos-hardware = {
      url = "github:NixOS/nixos-hardware";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Declarative partitioning: a host's disk layout is Nix, applied by
    # nixos-anywhere at install and mounted from the same file afterwards.
    disko = {
      url = "github:nix-community/disko";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = { self, nixpkgs, nixpkgs-unstable, home-manager, sops-nix, nixos-hardware, disko, ... }:
    let
      system = "x86_64-linux";
      # A real file in the way of a link is moved aside to <name>.hm-backup
      # rather than failing an activation. The NixOS hosts take it as Home
      # Manager's option; the standalone home as the variable `-b` would set,
      # which nh passes through to activation.
      hmBackup = "hm-backup";
      # One list, reaching both outputs. They take it by different routes:
      # nixosSystem builds its own pkgs from the nixpkgs.* options, so it is
      # handed this as a module below; homeManagerConfiguration builds none and
      # requires a package set, so one is instantiated here.
      allowUnfreePredicate = pkg:
        builtins.elem (nixpkgs.lib.getName pkg) [ 
          "claude-code" 
          "discord"
          "discord-unwrapped"
          "vscode"
          "code"               # vscode.fhs — the FHS wrapper is named after its binary
        ];

      # Replaces just the named packages with their unstable builds, keyed off
      # whichever package set is being extended so it works for both the
      # standalone pkgs below and the NixOS host's own set. The unstable import
      # carries the same unfree predicate so the unfree ones evaluate. Each is a
      # leaf application built against unstable's own libraries; anything in
      # the 26.05 set that takes one as an input gets the unstable build, and
      # no 26.05 system component does.
      #
      # discord: the packaged desktop core pins an OpenH264 build; the
      # server-delivered client downloads its own and deletes the rest. When
      # they disagree, H.264 streams show no video (error 2012). Drop this once
      # nixos-26.05's discord loads the build the client downloads.
      #
      # claude-code's wrapper puts its alsa-lib on LD_LIBRARY_PATH, which every
      # command it runs inherits. Unstable's alsa-lib needs a newer glibc than
      # 26.05's nix-ld loader, so a prebuilt binary run under it (WiseKiosk's
      # Playwright Chromium) fails to start. It takes 26.05's alsa-lib, which
      # unstable's newer glibc loads.
      unstableOverlay = _final: prev:
        let
          unstable = import nixpkgs-unstable {
            inherit (prev.stdenv.hostPlatform) system;
            config = { inherit allowUnfreePredicate; };
          };
        in
        {
          inherit (unstable) discord;
          claude-code = unstable.claude-code.override { inherit (prev) alsa-lib; };
        };

      pkgs = import nixpkgs {
        inherit system;
        overlays = [ unstableOverlay ];
        config = { inherit allowUnfreePredicate; };
      };

      # Home Manager against a distro Nix did not build — the Ubuntu WSL box.
      # targets.genericLinux fixes up XDG_DATA_DIRS and the session variables so
      # store packages reach a system that knows nothing about them; it is
      # meaningless on NixOS, hence here and not in the shared file. Username is
      # the argument because the WSL account differs from the module's default.
      genericLinuxHome = username: home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules = [
          ./home/wise.nix
          ./home/wsl.nix
          {
            targets.genericLinux.enable = true;
            home.username = username;
            home.homeDirectory = "/home/${username}";
            home.sessionVariables.HOME_MANAGER_BACKUP_EXT = hmBackup;
          }
        ];
      };

      nixosHost = hostModules: nixpkgs.lib.nixosSystem {
        modules = hostModules ++ [
          {
            nixpkgs.config.allowUnfreePredicate = allowUnfreePredicate;
            nixpkgs.overlays = [ unstableOverlay ];
          }
          sops-nix.nixosModules.sops
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            home-manager.backupFileExtension = hmBackup;
            home-manager.users.wise.imports = [
              ./home/wise.nix
              ./home/graphical-session.nix
            ];
          }
        ];
      };
    in
    {
      homeConfigurations = {
        # The Ubuntu WSL box: home/wise.nix plus home/wsl.nix. Named for the
        # user, which is the configuration `nh home switch` looks for.
        tjwise = genericLinuxHome "tjwise";
      };

      # The laptop, on the shared system (hosts/common.nix). The README's "What
      # you run" applies it; build-vm boots a host in QEMU to test a change
      # before it reaches the metal:
      #     nixos-rebuild build-vm --flake .#wise-p14s
      #
      # No `system` argument: nixpkgs.hostPlatform in each hardware file is what
      # sets it, and passing both is an eval conflict.
      nixosConfigurations = {
        wise-p14s = nixosHost [
          ./hosts/wise-p14s
          nixos-hardware.nixosModules.lenovo-thinkpad-p14s-amd-gen3
          disko.nixosModules.disko
        ];
      };

      # `just install-host` — installs a host over SSH onto a machine booted
      # from the stock NixOS installer. writeShellApplication shellchecks it.
      packages.${system}.install-host = pkgs.writeShellApplication {
        name = "install-host";
        runtimeInputs = with pkgs; [ nixos-anywhere gum rsync openssh sops git coreutils gnugrep findutils deadnix ];
        text = builtins.readFile ./scripts/install-host.sh;
      };

      checks.${system} = import ./checks.nix { inherit self pkgs; };
    };
}
