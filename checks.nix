# `nix flake check` — every check but gitleaks, which scans git history and a
# flake source carries none. Tools come from the flake's own pkgs, so the
# checks track flake.lock with nothing else to bump.
{ self, pkgs }:
let
  inherit (pkgs) lib;

  # The scripts read the tree through `git grep`, which scans tracked files —
  # the same set a git flake's source holds. The source has no .git, so the
  # check rebuilds an index over it.
  inTree = name: inputs: script:
    pkgs.runCommand name { nativeBuildInputs = [ pkgs.git ] ++ inputs; } ''
      cp -r ${self} tree
      chmod -R u+w tree
      cd tree
      git init -q
      git add -A
      ${script}
      touch $out
    '';
in
{
  # Every home and host instantiated to a .drv, none built: evaluation catches a
  # misspelled option or a missing module in about a minute, and the build is
  # what `nixos-rebuild build-vm` is for. Dropping the string context is what
  # keeps the closures out of this check's inputs. Names are discovered, so a
  # host added to flake.nix is covered without touching this file; the assert
  # stops an emptied group from passing by evaluating nothing.
  eval =
    assert self.homeConfigurations != { } && self.nixosConfigurations != { };
    pkgs.writeText "eval" (builtins.unsafeDiscardStringContext (lib.concatLines (
      lib.mapAttrsToList (n: c: "home ${n} ${c.activationPackage.drvPath}") self.homeConfigurations
      ++ lib.mapAttrsToList (n: c: "nixos ${n} ${c.config.system.build.toplevel.drvPath}") self.nixosConfigurations
    )));

  # nixfmt is deliberately absent: enforcing it would rewrite the comment layout
  # the sources use to explain themselves, a cost with no defect behind it.
  lint = pkgs.runCommand "lint" { nativeBuildInputs = [ pkgs.statix pkgs.deadnix ]; } ''
    cd ${self}
    statix check .
    deadnix --fail .
    touch $out
  '';

  privacy = inTree "privacy" [ ] "bash scripts/check-privacy.sh";
  sops = inTree "sops" [ ] "bash scripts/check-sops.sh";

  # writeShellApplication shellchecks the installer as it builds.
  install-host = self.packages.${pkgs.stdenv.hostPlatform.system}.install-host;
  install-host-tests = inTree "install-host-tests" [ pkgs.shellcheck pkgs.rsync ] ''
    shellcheck tests/install-host-vm.sh tests/home-copy-exclude.sh
    bash tests/home-copy-exclude.sh
  '';
}
