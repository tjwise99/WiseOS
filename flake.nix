{
  description = "WiseOS — NixOS and Home Manager configuration for the laptop";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # master tracks nixos-unstable, and follows this flake's nixpkgs so the
    # system and the home evaluate against one package set. Crossing a Home Manager
    # branch with another nixpkgs branch is the usual source of eval errors.
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Secrets encrypted at rest, decrypted into /run/secrets at activation —
    # never into the world-readable store. Follows this flake's nixpkgs for the
    # same one-package-set reason as home-manager above.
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

  outputs = { self, nixpkgs, home-manager, sops-nix, nixos-hardware, disko, ... }:
    let
      system = "x86_64-linux";
      pkgs = nixpkgs.legacyPackages.${system};

      nixosHost = hostModules: nixpkgs.lib.nixosSystem {
        modules = hostModules ++ [
          {
            nixpkgs.config.allowUnfreePredicate = pkg:
              builtins.elem (nixpkgs.lib.getName pkg) [
                "claude-code"
                "discord"
                "discord-unwrapped"
                "vscode"
                "code"               # vscode.fhs — the FHS wrapper is named after its binary
              ];
          }
          sops-nix.nixosModules.sops
          home-manager.nixosModules.home-manager
          {
            home-manager.useGlobalPkgs = true;
            home-manager.useUserPackages = true;
            # A real file in the way of a link is moved aside to
            # <name>.hm-backup rather than failing an activation.
            home-manager.backupFileExtension = "hm-backup";
            home-manager.users.wise.imports = [
              ./home/wise.nix
              ./home/graphical-session.nix
            ];
          }
        ];
      };
    in
    {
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
