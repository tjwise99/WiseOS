# WiseOS

NixOS and Home Manager configuration for the laptop. It now runs on bare metal, having replaced the
install it was built and tested against; that migration is the runbook in
[`docs/install.md`](docs/install.md).

The layout was designed so nothing had to wait for a NixOS machine to exist, and that property still
earns its keep: `nixos-rebuild build-vm` boots the full system config in QEMU from the same flake, so
a change can be proved in a VM before it reaches the metal. The one host-specific file,
`hosts/wise-laptop/hardware-configuration.nix`, is written by `nixos-generate-config` with
`/dev/disk/by-uuid/` devices, which `just check-privacy` rejects; reduce them to labels, as the
placeholder does, before committing it.

## Why this is not in `dotfiles`

The obvious move is a `nix/` directory inside [`dotfiles`](https://github.com/tjwise99/dotfiles),
and that repo is where this will probably end up. It is separate for now because that repo is
shared with a WSL box, and sharing has a cost during the phase where things are half-written:

- `tools/sync.sh` runs on a 20-minute timer on **both** machines, and rebases each onto the other.
  Files added here would land on the WSL box within 20 minutes. Nothing would _execute_ — sync does
  git operations only, and never runs `./install` — but the files arrive regardless.
- That sync also runs `tools/check-manifest.py --deployed`, which asserts every tracked file is
  deployed by some profile. Nix config is read by `nix`, not symlinked into `$HOME`, so it fails
  that gate. A failure writes `~/.dotfiles-sync-failed`, which `shell/interactive.sh` prints at
  every new shell — on the WSL box, without anyone touching it.
- A flake in a repo that auto-commits every 20 minutes publishes half-written expressions and
  churns `flake.lock`.

None of that is hard to fix — `nix` joins `EXEMPT_DIRS` in the manifest gate, and Nix steps stay out
of `profiles/base.conf.yaml` so the WSL host never runs them. It just buys nothing yet. The
argument for cohousing is atomic commits when a package moves from `packages/manifest.yaml` to
`home.packages`, and that does not apply until things actually start moving. `git subtree add
--prefix=nix` folds this in later with history intact.

## Layout

| Path                   | Contents                                                           |
| ---------------------- | ------------------------------------------------------------------ |
| `flake.nix`            | Inputs and the two outputs, sharing one nixpkgs pin                |
| `home/wise.nix`        | Home Manager userland — the NixOS laptop and the WSL box           |
| `hosts/wise-laptop/`   | The system config, and the hardware file the installer regenerates |
| `justfile`, `scripts/` | The checks, and `just verify` — the one recipe CI runs             |

## The two outputs

The NixOS laptop and the WSL home config, both evaluating against the same `nixpkgs`, so what is
proved in one is true in the other.

```sh
sudo nixos-rebuild switch --flake .#wise-laptop # apply to the laptop
nixos-rebuild build-vm    --flake .#wise-laptop # build a bootable QEMU VM, then ./result/bin/run-*-vm
home-manager switch       --flake .#wsl         # apply the shared userland on the WSL box
```

`nixos-rebuild build-vm` needs no NixOS and no root. The QEMU module overrides `fileSystems` with
`mkVMOverride`, which is why the placeholder devices in `hardware-configuration.nix` do not matter
in a VM.

## Checks

`just verify` — CI runs this one recipe, so the two cannot drift. `just --list` names each check.

Nothing builds. Every output is evaluated to a derivation path, which catches a misspelled option or
a missing module in about a minute; the build itself is exercised by `nixos-rebuild build-vm` above.
Output names are discovered rather than listed, so a host added to `flake.nix` is covered without
touching the check.

`check-privacy` is the one worth knowing about, because this repo is public and a credential scanner
cannot see what leaks here: a disk UUID, an SSID or a wireless passphrase is not credential-shaped,
and together they fingerprint a machine and its network.

**Run `just check-privacy` for what it enforces — it prints every check by name.** No list is kept
here on purpose. Nothing compares a list in this file to the patterns in the script, so a copy goes
stale the first time a pattern is added, with nothing to say so; a review of this repo found the
justfile and this README had already drifted apart from the script in different directions, each
omitting the one credential the config actually contains.

**What the two scanners cover, stated precisely rather than as a promise:**

- `check-secrets` (gitleaks) covers **credential shapes**, in the worktree and in history. That is
  its job and it does it — a committed `age` secret key is caught, for one.
- `check-privacy` covers **identity**: the shapes it prints, none of which are credential-shaped, so
  no credential scanner looks for them.
- Neither covers **the same fact spelled another way** — a MAC written as an EUI-64 link-local IPv6
  address is a MAC, and is not matched — nor identity with no distinctive shape at all, such as a
  `machine-id`, an FQDN or a device serial.

So the list is closed on purpose: a shape is added when this configuration produces one, not when
someone thinks of one. Enumerating identity cannot succeed, because one fact has unbounded
spellings, and a longer list would buy the appearance of coverage rather than coverage. The control
that does not depend on a pattern — a secret with a correct encrypted home rather than a shape to be
caught — is now in place with sops-nix; see [Secrets](#secrets).

## Secrets

`sops-nix` encrypts secrets at rest in the repo and decrypts them at activation into `/run` — never
into the world-readable `/nix/store`, and never as plaintext in a committed file. Today there is one:
`wise_password_hash`, the `wise` account's login hash, in `hosts/wise-laptop/secrets.yaml`.

One age key does three jobs, and its private half is in the repo for none of them. It lives at
`~/.config/sops/age/keys.txt` on this dev host, where the `sops` CLI uses it to edit the repo; the
QEMU VM does not get it (see below); and on metal it is placed at `/var/lib/sops-nix/key.txt` at
install time, which is where the running system reads it. `.sops.yaml` records only the _public_ key.

```sh
# Edit or add a secret (opens the decrypted file in $EDITOR, re-encrypts on save):
SOPS_AGE_KEY_FILE=~/.config/sops/age/keys.txt \
  nix shell nixpkgs#sops -c sops hosts/wise-laptop/secrets.yaml

# Re-wrap every secret for a changed recipient list in .sops.yaml (no plaintext exposed):
nix shell nixpkgs#sops -c sops updatekeys hosts/wise-laptop/secrets.yaml
```

The committed hash is the real `wise` login hash, encrypted at rest — only the age key decrypts it,
so committing it to this public repo exposes nothing. Rotate it any time with the `sops` command
above; to set it on a fresh checkout, see [`docs/install.md`](docs/install.md).

The password is a per-user secret, so it is decrypted _before_ users are created
(`neededForUsers`), a phase that runs before systemd has mounted anything. The VM deliberately does
not carry the secret — it could, over a stage-1 9p share of the host key, but that would pin this
public config to one host's key path; it keeps `initialPassword = "changeme"` instead, and the metal
install is where the real path runs, verified in `docs/install.md` before the reboot.

## Installing on metal

[`docs/install.md`](docs/install.md) is the runbook: what to save before wiping, the disk-layout
decision (wipe vs dual-boot on the 512 M ESP), partitioning to the `nixos`/`BOOT` labels the config
names, placing the age key, and the first-boot verification that the password decrypted without
reaching the store.

## Home Manager owns packages, not files

`home/wise.nix` sets `home.packages` and nothing else, on purpose.

Every dotfile in `$HOME` is a Dotbot symlink into `~/dotfiles` — 29 of them. Home Manager wants to
own those same paths and refuses to clobber files it did not create, so a `programs.*` block that
writes config would contend with Dotbot for the same target. Migrating a path is a deliberate,
one-at-a-time change: add the Home Manager module _and_ remove the link from
`profiles/base.conf.yaml` in the same commit. Until then, Dotbot owns files and Nix owns packages,
and the boundary is clean.

`targets.genericLinux.enable` is what makes this work on a non-NixOS host — it fixes up
`XDG_DATA_DIRS` and the session variables so packages contribute man pages, icons and `.desktop`
entries to a system Nix did not build.

## Pinning

`nixpkgs` is `nixos-26.05` and `home-manager` is `release-26.05`. These move together — a Home
Manager release tracks a nixpkgs release, and crossing them is the ordinary cause of evaluation
errors. `home-manager` follows this flake's `nixpkgs` so only one package set is ever in play.

The one exception is `nixpkgs-unstable`, which nothing follows. `unstableOverlay` in `flake.nix`
lifts a short list of leaf applications from it, each with the reason and the condition for moving
it back to 26.05.

`stateVersion` in both configs records the release whose defaults they were written against. It is
not a version to bump for freshness; changing it opts into changed stateful defaults.

## Nix on Manjaro

Installed from Manjaro's `extra` repo rather than the upstream installer, so it is declared the same
way every other package on that host is. Two things the package does not do on its own:

- `/nix/store` and the database do not exist until `nix-store --init` is run as root. The shipped
  tmpfiles config creates only the socket and build directories.
- Flakes and the new CLI are off by default; `/etc/nix/nix.conf` needs
  `experimental-features = nix-command flakes`.

There is no `nix-users` group on Arch — the daemon socket is mode `0666`, so any user can connect
once `nix-daemon.socket` is enabled.

Reversible with `pacman -R nix && sudo rm -rf /nix /etc/nix`.

## First boot

`systemd.services.dotfiles-provision` clones [`dotfiles`](https://github.com/tjwise99/dotfiles) and
runs its `./install` once, guarded by `~/.dotfiles-provisioned`. A failure leaves that marker
unwritten, so the next boot retries rather than the machine being stuck half-configured.

It is a unit of its own rather than a `home.activation` step, because `home-manager-wise.service`
has `TimeoutStartSec=5m` and the install runs `mise install` and builds gh-review with cargo — activation would be killed mid-build. It
clones over **HTTPS**, because a fresh machine has no SSH keys (`local/` is deliberately unsynced),
which means `tools/sync.sh` cannot push until the remote is switched:

```sh
git -C ~/dotfiles remote set-url origin git@github.com:tjwise99/dotfiles.git
```

Until then the shell reports a sync failure at every prompt. That is the chosen trade, not a bug.

## What NixOS does not give you

Everything below was found by booting this config, and each one reads as a broken desktop rather
than a missing declaration. They are recorded because the symptom never resembles the cause.

**There is no baseline.** Manjaro's ISO supplied i3, polybar, picom, rofi, dunst, alacritty, X and
lightdm implicitly — none of them appear in `dotfiles/packages/manifest.yaml`, whose `manjaro:` tier
is empty. On NixOS nothing exists undeclared, so the desktop package list had to be _derived_ from
the exec targets in `i3/config`, and the fonts from what the theme templates name by string. That
discovery is the real cost of the move, and most of its value.

**A `shell:` step does not inherit the unit's PATH.** dotbot runs them with `$SHELL`, systemd sets
`$SHELL` from the declared login shell, and NixOS's `/etc/zshenv` sources `/etc/set-environment`,
which **assigns** `PATH` rather than extending it. So anything a `shell:` step needs must be in
`environment.systemPackages`; the unit's own `path` only covers `./install` itself and the clone.
The symptom was `python3: command not found` from a unit whose PATH demonstrably contained it.

**mise's prebuilt runtimes are binaries NixOS cannot run.** mise's Node asks for `/lib64/ld-linux-x86-64.so.2`, which
does not exist. `programs.nix-ld.enable` supplies a loader; its default library set already covers
`libstdc++` and `libgcc`. Keeping mise rather than moving runtimes to Nix is deliberate — mise is
what gives the laptop and the WSL box one pinned version, and migrating only this host breaks that
parity.

**The session beats provisioning, so i3 loads the wrong config.** Autologin starts i3 while
`dotfiles-provision` is still compiling, before `~/.config/i3` exists, so i3 falls back to the
packaged config — no bar, no theme, and nothing to run `theme/session.sh` until the next login. The
unit restarts i3 once the tree is in place. `restart`, not `reload`: reload re-reads the file i3
already loaded, which is the store path, so it changes nothing while appearing to work.

**A hardcoded output name is fatal, not cosmetic.** `theme/polybar.ini.tmpl` named `eDP-1`; polybar
exits with `Monitor not found or disconnected` rather than falling back, so the bar is absent
entirely. Fixed upstream in dotfiles as `${env:MONITOR:}`.

**Compositing on an emulated GPU is unusable.** The VM runner passes QEMU no video device at all.
`-vga qxl` helps and is not enough; `i3/picom-launch.sh` now skips under `systemd-detect-virt`.

## Open

- Wifi, backlight, suspend and Intel graphics remain untested: a VM has no radio and no real GPU.
  Their first real test is on hardware, from the installer USB where iterating is still possible.
