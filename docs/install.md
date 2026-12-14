# Installing a host on metal

One command on an existing machine installs a host onto a machine booted from the stock NixOS installer:
`just install-host`. It partitions the disk from the host's disko layout, builds the system on the
existing machine and streams it over with the sops age key and your saved wifi networks, writes the
host's hardware file back into this checkout, proves the passwords landed, and copies your home
across. Written for `wise-p14s` (ThinkPad P14s Gen 3, AMD); another host needs a `disk.nix` beside
its `default.nix` and disko in its module list in `flake.nix`.

The end state: the laptop boots NixOS, the `wise` account logs in with a password that was never
committed in plaintext or copied into `/nix/store`, the existing machine's home directory is the new
one's, and the host's real hardware file is waiting in this checkout to be committed.

## Before you start

**Turn Secure Boot off.** systemd-boot is unsigned, and the laptop ships with Secure Boot on, so it
would refuse to start the installed system. In the firmware setup (F1 at power-on on a ThinkPad):
*Security → Secure Boot → Off*. F12 at power-on is the boot menu for the USB.

**Your home comes across**, so nothing in it needs saving first: SSH keys, the GitHub login in
the keyring, `~/dotfiles` and its unsynced `local/`, `~/code`, browser and Claude state, and the age
key at `~/.config/sops/age/keys.txt`. What [`scripts/home-copy.exclude`](../scripts/home-copy.exclude)
names is left behind — caches, toolchains, and each project's `.venv` and `node_modules` — and is
rebuilt at first boot. For a machine that is not replacing this one, `--no-home` copies nothing: it
starts from an empty home, with none of the above.

**Your wifi comes across too.** iwd's saved networks in `/var/lib/iwd` travel with the install
(read with `sudo` on the existing machine), never through this repo.

**What does not come across.** Docker's images and volumes live under `/var/lib/docker` on the old
root, not in `/home`; rebuild what you need.

**Your login password** is in `hosts/secrets.yaml`, encrypted, and shared by every host. To change
it before installing:

```sh
# Type the new password; copy the $y$... line. -m yescrypt matches NixOS's default.
nix shell nixpkgs#mkpasswd -c mkpasswd -m yescrypt

# Open the encrypted file in $EDITOR, replace the wise_password_hash value, save.
SOPS_AGE_KEY_FILE=~/.config/sops/age/keys.txt \
  nix shell nixpkgs#sops -c sops hosts/secrets.yaml
```

## Disk layout

[`hosts/wise-p14s/disk.nix`](../hosts/wise-p14s/disk.nix) is the layout, as disko applies it at
install and as the system mounts it afterwards. The whole disk is wiped; Windows goes with it.

| Partition | Size | Filesystem label | Mounted at |
| --- | --- | --- | --- |
| ESP | 1 GiB | `BOOT` | `/boot` |
| swap | 16 GiB | `swap` | swap |
| root | 120 GiB | `nixos` | `/` — the Nix store and Docker's images live here |
| home | the rest | `home` | `/home` |

`/home` is its own partition so a later reinstall can reformat `/` and keep it.

## Install

**On the new laptop**, boot the installer USB, join the network — `nmtui` for wifi (the installer
runs NetworkManager), or plug in ethernet — and let the existing machine in as root with the public keys
GitHub already holds for you:

```sh
sudo mkdir -p /root/.ssh
curl -fsSL https://github.com/tjwise99.keys | sudo tee /root/.ssh/authorized_keys
ip -brief address          # the address for the next step
```

Both machines need to be on the same network; a guest network that isolates its clients will not
do. Ethernet on both makes the home copy — about 30 GB — far quicker.

**On the existing machine**, close Brave and Claude Code so their databases are not copied mid-write,
then from this checkout:

```sh
just install-host wise-p14s root@<address>
```

It refuses any machine that is not running the NixOS installer, shows the target's machine, memory
and disk, and erases nothing until you type the host's name. Then, each step reported as it goes:

1. **Partition** the disk from `disk.nix`, mount it at `/mnt`, and write the machine's
   `hardware-configuration.nix` — kernel modules and CPU, no filesystems — into
   `hosts/wise-p14s/` in this checkout.
2. **Build** the system here — most of it is already in this laptop's store — stream it over, place
   the age key at `/var/lib/sops-nix/key.txt` and the wifi networks in `/var/lib/iwd`, and run
   `nixos-install`.
3. **Check** that `wise` and `root` got their password hash. root shares wise's password.
4. **Copy your home** into `/mnt/home/wise` with rsync, less `scripts/home-copy.exclude`. The files
   keep uid 1000 and gid 100, which are `wise` and `users` on the new system, so nothing needs `chown`.
   `--no-home` skips this step.
5. **Reboot**, when you say so.

The home goes last, so if the copy stops, the system is already installed: the script prints the
one `rsync` that resumes it. A failure before that is fixed by running the command again, which
starts over from partitioning.

## First boot

Pull the USB stick and log in as `wise`. Prove the secret path did what it claims — decrypted, and
never in the store:

```sh
sudo test -f /run/secrets-for-users/wise_password_hash && echo "decrypted at boot: yes"
grep -rl "$(sudo cat /run/secrets-for-users/wise_password_hash)" /nix/store 2>/dev/null \
  && echo "LEAKED INTO STORE" || echo "not in store: good"
```

The wifi networks this laptop knew are already saved, so the network comes up by itself.
Home Manager's activation finds `~/dotfiles` in the copied home, so it clones nothing, and has
already linked the configs into it. Everything else that lives in your home — SSH keys,
the GitHub login (the keyring unlocks with the same password), the `sops` key — already works.

After `--no-home`, activation clones `~/dotfiles` over HTTPS instead, and the home holds nothing
else: no SSH key, GitHub login or `sops` key until you add them. The system's own copy of the age
key is in `/var/lib/sops-nix`, so the password decrypts at boot either way.

**Rebuild what the copy left out.** The global runtimes come from Nix, so only what each tool
fetches for itself is missing: Neovim's language servers, then each project's own pins and
environment as you next work in it:

```sh
nvim --headless +MasonToolsInstallSync +qa       # Neovim's language servers
cd ~/code/<project> && mise install && uv sync   # or npm ci, for a node_modules
```

npm and Go refill their caches on the next build.

**Check the battery limit.** The P14s charges only below 75% and stops at 80%; confirm the firmware
took it — this should print `75` then `80`:

```sh
cat /sys/class/power_supply/BAT0/charge_control_{start,end}_threshold
```

**Update the firmware.** fwupd is on; a refurbished unit's BIOS and embedded controller are often
behind, and Qualcomm wifi and suspend are where that shows. Lenovo publishes ThinkPad firmware
through LVFS, but check that this model is listed before relying on it. Stay on AC power: a BIOS
update reboots into its flasher.

```sh
fwupdmgr refresh
fwupdmgr get-updates      # lists what LVFS has for this machine, if anything
fwupdmgr update
```

**Commit the hardware file.** `just install-host` wrote it into the existing machine's checkout; review
its diff against the stand-in, run `just verify`, and land it through a PR. From then on, `rebuild-nix`
(or `sudo nixos-rebuild switch --flake ~/code/WiseOS`) rebuilds whichever host it runs on, picked
by hostname.

## What is only testable here

A VM has no radio and no real GPU, so wifi (Qualcomm, `ath11k`), suspend, the backlight and the
amdgpu display get their first real exercise now. Test them while the installer USB is still to
hand — iterating on a suspend or display problem is far cheaper from there.

## Testing the install without hardware

`tests/install-host-vm.sh <installer.iso>` runs the whole of `just install-host` against a QEMU
machine booted from that ISO, on an NVMe disk sized like the P14s's, with a small test home and a
throwaway copy of this checkout. It hands the installer your SSH key through an SMBIOS credential
instead of the `curl` above, and checks: the generated hardware file has no filesystems and passes
the lint check; the home landed without `.cache` and owned `1000:100`; the age key and wifi networks
are in place. It then boots the installed disk — the copy adds an sshd for the test — and checks
the system reached `running`, Home Manager activated over the copied home's stale links, and
`/home` is the home partition, and leaves a screenshot. `NO_HOME=1` runs it with `--no-home` instead,
and checks nothing was copied and first activation cloned dotfiles into the empty home.
