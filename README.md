# WiseOS

NixOS and Home Manager configuration for a ThinkPad — `wise-p14s` (P14s Gen 3, AMD) — and the Home
Manager userland of a WSL box. Putting a host onto a wiped disk is
the runbook in [`docs/install.md`](docs/install.md).

`nixos-rebuild build-vm` boots a host's full system config in QEMU from the same flake, so a change
can be proved in a VM before it reaches the metal. `just install-host` puts a host onto new hardware
from an existing machine in one command, and `tests/install-host-vm.sh` proves that end to end
without any.

## Why this is not in `dotfiles`

[`dotfiles`](https://github.com/tjwise99/dotfiles) holds what the config files say, and its
`tools/sync.sh` commits and pushes it every 20 minutes with no pull request — editing a file there
is live at once. This repo holds how a machine is built, and a mistake in it can leave a machine
unbootable, so it goes through a pull request and CI before anything switches. Merging the two
would force one workflow on both: config edits through pull requests, or Nix auto-published every 20
minutes, half-written expressions and `flake.lock` churn included.

The line between them: Home Manager installs every package and makes every link; `dotfiles` is the
files the links point at. Nothing in `dotfiles` deploys, installs or checks anything.

## Layout

| Path                   | Contents                                                           |
| ---------------------- | ------------------------------------------------------------------ |
| `flake.nix`            | Inputs and the outputs, sharing one nixpkgs pin                    |
| `home/wise.nix`        | What every machine gets: packages, runtimes, the shared links, gh-dash, ccstatusline, zsh plugins, the sync timer, the first-run clone of `~/dotfiles` |
| `home/graphical-session.nix` | The desktop's packages, links and session services for a machine with a screen |
| `home/wsl.nix`         | The WSL box's nh flake and always-on Claude lead session           |
| `home/gh-dash.patch`   | The `is:blocked` filter, milestone column and switcher change applied to nixpkgs' gh-dash |
| `hosts/common.nix`     | The system every NixOS host shares                                 |
| `hosts/secrets.yaml`   | The encrypted secrets every NixOS host decrypts                         |
| `hosts/<host>/`        | One host: its hostname, quirks, hardware file and disko `disk.nix` |
| `checks.nix`           | The flake checks `nix flake check` runs                            |
| `justfile`, `scripts/` | `just verify` — the one recipe CI runs — the check scripts, and `just install-host` |
| `tests/`               | Fixtures for the checks, and the install's end-to-end VM test      |

## The outputs

The laptop and the WSL home config, both evaluating against the same `nixpkgs`, so what is
proved in one is true in the other. `wise-p14s` adds nixos-hardware's
`lenovo-thinkpad-p14s-amd-gen3` profile in `flake.nix`. What a machine gets is its list of Home
Manager imports in `flake.nix`: `home/wise.nix` on every machine, plus `home/graphical-session.nix`
on the laptop or `home/wsl.nix` on the WSL box. There are no switches inside the files.

## What you run

This checkout lives at `~/code/WiseOS` on every host.

```sh
nh os switch --ask                                                     # the laptop: system, packages, runtimes and links
nh home switch --ask                                                   # the WSL box: packages, runtimes and links
nixos-rebuild build-vm --flake ~/code/WiseOS#wise-p14s                 # build a bootable QEMU VM, then ./result/bin/run-*-vm
```

`nh` builds from `~/code/WiseOS`, prints the package diff against what is running, and with `--ask`
waits for a yes before activating. On the laptop `nh os test` activates without a boot entry,
`nh os info` lists the generations, and a weekly clean timer (`hosts/common.nix`) is the garbage
collector.

A real file in the way of a link is moved aside to `<name>.hm-backup` (`hmBackup` in `flake.nix`). On
the WSL box that takes a shell started after the first switch, which is why the bootstrap's first
switch passes `-b hm-backup`. A symlink in the way is never backed up, so it has to be removed by hand.

Two units come from Home Manager on every host: `dotfiles-sync.timer`, which runs `tools/sync.sh`
every 20 minutes, and the user tmpfiles rule that ages out `/tmp/claude-<uid>`. On a machine with a
screen `home/graphical-session.nix` adds the session services; `systemctl --user restart theme`
re-renders the theme. On the WSL box `claude-lead.service` starts the always-on Claude lead (tmux
session `wsl-lead-dispatcher`); lingering, which lets it start at
boot with no login, is a one-time step of the bootstrap because it needs root.

`nixos-rebuild build-vm` needs no NixOS and no root. The QEMU module overrides `fileSystems` with
`mkVMOverride`, which is why the devices a `hardware-configuration.nix` names do not matter in a
VM.

## Checks

`just verify` — CI runs this one recipe, so the two cannot drift. It runs gitleaks, then
`nix flake check -L`; `checks.nix` lists the checks and says why each is shaped as it is. Build one
alone with `nix build -L .#checks.x86_64-linux.<name>`, adding `--rebuild` to rerun one already
built.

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
`wise_password_hash`, the `wise` account's login hash, in `hosts/secrets.yaml`, shared by every NixOS host.

One age key does three jobs, and its private half is in the repo for none of them. It lives at
`~/.config/sops/age/keys.txt` on this dev host, where the `sops` CLI uses it to edit the repo; the
QEMU VM does not get it (see below); and on each NixOS host it is placed at `/var/lib/sops-nix/key.txt` at
install time, which is where the running system reads it. `.sops.yaml` records only the _public_ key.

```sh
# Edit or add a secret (opens the decrypted file in $EDITOR, re-encrypts on save):
SOPS_AGE_KEY_FILE=~/.config/sops/age/keys.txt \
  nix shell nixpkgs#sops -c sops hosts/secrets.yaml

# Re-wrap every secret for a changed recipient list in .sops.yaml (no plaintext exposed):
nix shell nixpkgs#sops -c sops updatekeys hosts/secrets.yaml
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

`just install-host <host> root@<address>`, run from this checkout on an existing machine, installs a
host onto one booted from the stock NixOS installer: it partitions from the host's `disk.nix` with
disko, writes the generated hardware file (no filesystems) back into this checkout, builds and
installs with nixos-anywhere along with the age key and this machine's saved wifi, checks the
passwords landed, and copies the home across unless told `--no-home`.
[`docs/install.md`](docs/install.md) is the runbook around it — firmware, the three lines typed on
the installer, and first boot.

## Home Manager owns packages and links

Home Manager installs everything and makes every link in `$HOME`. Each link is
`mkOutOfStoreSymlink` to the live checkout in `~/dotfiles`, so an edit there takes effect at once
and needs no switch. Whole folders are linked, never their files, because apps write new files into
them (skills' trash, theme output, the plugin lock). A linked file that an app replaces with a real
one is moved to `.hm-backup` at the next switch and the link restored, with no error.

No `programs.*` block that writes config is used: `programs.gh` would write its own
`gh/config.yml` over the linked one, and `programs.zsh` would generate `.zshrc`. gh finds the patched
gh-dash through one linked file in its extensions folder, and zsh reads its plugins from
`~/.local/share/zsh/plugins`, one linked folder of Nix store paths that is the same on every host.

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

## First boot

Home Manager's activation clones [`dotfiles`](https://github.com/tjwise99/dotfiles) when
`~/dotfiles/.git` is missing, on every machine, WSL included; installing the Home Manager config is
the whole bootstrap. On NixOS activation runs at boot, before login, and clones when the network is
up. It clones over **HTTPS**, because a fresh machine has no SSH keys (`local/` is deliberately
unsynced), and sets an SSH push URL on that clone so `tools/sync.sh` can push once a key exists.
Every later activation finds the checkout and does nothing.

A clone that misses the network, such as an offline first boot or wifi still associating, warns and
activation carries on: the links are made, dangling, and the next boot or switch clones again. Until
then the first session comes up on Sway's packaged config. Its terminal and launcher keys name foot
and wmenu, which this config does not install, so that session has no terminal: `$mod+Shift+e` logs
out, or use a TTY, then reboot or switch.

## What NixOS does not give you

Everything below was found by booting this config, and each one reads as a broken desktop rather
than a missing declaration. They are recorded because the symptom never resembles the cause.

**There is no baseline.** A conventional distribution's ISO supplies the desktop implicitly — a window
manager, bar, launcher, notifier, terminal and display manager all arrive without being asked for. On NixOS
nothing exists undeclared, so the desktop package list had to be _derived_ from
the exec targets in `sway/config`, and the fonts from what the theme templates name by string. That
discovery is most of the cost of a NixOS desktop, and most of its value.

**mise's prebuilt runtimes are binaries NixOS cannot run.** The global runtimes come from Nix, but
a project that pins its own tools through mise gets prebuilt ones, and mise's Node asks for
`/lib64/ld-linux-x86-64.so.2`, which does not exist. `programs.nix-ld.enable` supplies a loader; its
default library set already covers `libstdc++` and `libgcc`.

**The VM runner passes QEMU no video device at all.** `-vga qxl` gives Sway one, and it renders
there with no further setting.
