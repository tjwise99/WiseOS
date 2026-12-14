# WiseOS

## Work lives in pull requests, not tickets

This repo does not use tickets. A change goes on a branch and lands through a pull request into
`main`; the PR body carries what a ticket would — what changes, why, and the decisions behind it.
Do not open an issue to track work here.

A design worked through `/design-first` ends at its approved design page, and the PR links that page
in place of an issue. The ticket-driven flow — `/work-ticket`, `/discover`, `/link-pr`, and the
ticket's rulings block — does not apply; the PR body holds the rulings.

## A change is tested from its branch, before its PR is called ready

A build and `just verify` prove the configuration evaluates and builds, not that it works. A change
to packages, the session or a service is exercised on the running system, and the PR says what was
and was not exercised. Nothing waits for a merge: every step below runs against the checked-out
branch.

**In the VM.** `nix build .#nixosConfigurations.wise-p14s.config.system.build.vm`, boot it with
`NIX_DISK_IMAGE=<scratch>/x.qcow2 QEMU_OPTS="-display none"`, and drive it over
`ssh -p 2222 wise@localhost`: the `vmVariant` in `hosts/common.nix` autologs into Sway and authorizes
the laptop's key. Launch apps with `swaymsg exec`, inspect with `swaymsg -t get_tree`, screenshot with
`grim`. Stop it with `pkill -f qemu-system`; a pattern containing the host name also matches the
shell running `pkill`. gnome-keyring asks for a new keyring password on the first secret use, since
autologin never unlocks it, and blocks Brave until dismissed. A change to the install path runs
`tests/install-host-vm.sh <installer.iso>`, and `NO_HOME=1` for the `--no-home` path.

**On the laptop.** `rebuild-nix` builds whatever this checkout has checked out, so a change that
needs real hardware (battery, wifi, suspend, GPU) is checked here from the branch: build
`.#nixosConfigurations.wise-p14s.config.system.build.toplevel`, then
`pkexec <out>/bin/switch-to-configuration test`. That activates it live with no boot entry, and a
reboot reverts it. Boot-time behaviour needs a `switch` and a reboot.
