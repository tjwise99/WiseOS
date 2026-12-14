# WiseOS

## Favour the change that removes upkeep

WiseOS is a laptop, not a software project to maintain. When weighing work, favour what deletes code
or a recurring chore over what adds tooling, gates or docs to keep up, and don't promote notes or
roadmaps into repo docs, tickets or process.

## Work lives in pull requests, not tickets

A change goes on a branch and lands through a PR into `main`, whose body carries what changes, why,
and the decisions behind it. Do not open an issue to track work. A `/design-first` design ends at its
approved design page, which the PR links in place of an issue; `/work-ticket`, `/discover`,
`/link-pr` and a ticket's rulings block do not apply — the PR body holds the rulings.

## A change is tested from its branch, before its PR is called ready

A build and `just verify` prove the configuration evaluates and builds, not that it works. A change to packages,
the session or a service is exercised on the running system from the checked-out branch, and the PR
says what was and was not exercised.

**In the VM.** Build as the README does (`nixos-rebuild build-vm --flake .#wise-p14s`), boot
`./result/bin/run-wise-p14s-vm` with `NIX_DISK_IMAGE=<scratch>/x.qcow2 QEMU_OPTS="-display none"`,
and drive it over `ssh -p 2222 wise@localhost` — the `vmVariant` in `hosts/common.nix` autologs into
Sway and authorizes the laptop's key. Launch apps with `swaymsg exec`, inspect with
`swaymsg -t get_tree`, screenshot with `grim`. Stop it with `pkill qemu-system`, which matches the
process name; `pkill -f` matches command lines, the shell running it included. Autologin never unlocks gnome-keyring, so the first
secret use asks for a new keyring password and blocks Brave until dismissed. An install-path change
runs `tests/install-host-vm.sh <installer.iso>`, and `NO_HOME=1` for `--no-home`.

**On the laptop**, for anything needing real hardware (battery, wifi, suspend, GPU). The laptop runs
whatever a checkout builds, not what is merged: from the checkout holding the branch (a worktree
included), build `.#nixosConfigurations.wise-p14s.config.system.build.toplevel` and run
`pkexec <out>/bin/switch-to-configuration test`. That activates it live with no boot entry, and a
reboot reverts it. Boot-time behaviour needs `switch` and a reboot.
