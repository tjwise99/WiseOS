default:
    @just --list

[doc('Everything CI runs: every flake check, then gitleaks over the tree and its history')]
verify:
    nix flake check -L
    just check-secrets

[group('checks')]
[doc('Nothing machine-identifying is committed. Run it for the list — it prints what it enforced')]
check-privacy:
    bash scripts/check-privacy.sh

[group('checks')]
[doc('No credential material in the working tree, or anywhere in history — outside the flake checks, whose source has no history')]
check-secrets:
    nix run --inputs-from . nixpkgs#gitleaks -- dir . --no-banner --redact
    nix run --inputs-from . nixpkgs#gitleaks -- git . --no-banner --redact

[doc('Install a host over SSH onto a machine booted from the NixOS installer — e.g. just install-host wise-p14s root@<address>')]
install-host host target *args:
    nix run .#install-host -- {{host}} {{target}} {{args}}
