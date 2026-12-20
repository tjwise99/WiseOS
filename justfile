default:
    @just --list

[doc('Everything CI runs: gitleaks over the tree and its history, then every flake check')]
verify: check-secrets
    nix flake check -L

[doc('Nothing machine-identifying is committed. Run it for the list — it prints what it enforced')]
check-privacy:
    bash scripts/check-privacy.sh

[doc('No credential material in the working tree, or anywhere in history')]
check-secrets:
    nix run --inputs-from . nixpkgs#gitleaks -- dir . --no-banner --redact
    nix run --inputs-from . nixpkgs#gitleaks -- git . --no-banner --redact

[doc('Install a host over SSH onto a machine booted from the NixOS installer — e.g. just install-host wise-p14s root@<address>')]
install-host host target *args:
    nix run .#install-host -- {{host}} {{target}} {{args}}

[doc('Open the ScummVM launcher, or pass a target to start that game — e.g. just pajama-sam pajama2-win-us')]
pajama-sam *args:
    nix run --inputs-from . nixpkgs#scummvm -- {{args}}
