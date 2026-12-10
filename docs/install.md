# Installing a host on metal

The runbook for putting one of this flake's hosts onto a wiped disk. It is written for `wise-p14s`
(ThinkPad P14s Gen 3, AMD); for another host, substitute its name wherever `wise-p14s` appears.
Read it through once before starting: the partitioning step has no undo, and step 3 needs the old
laptop on the same network.

The end state: the laptop boots NixOS, the `wise` account logs in with a password that was never
committed in plaintext or copied into `/nix/store`, the old laptop's home directory is the new one's,
and the host's real hardware file is committed.

## Before you start

**Your home comes across whole** (step 3), so nothing in it needs saving first: SSH keys, the
GitHub login in the keyring, `~/dotfiles` and its unsynced `local/`, `~/code`, browser and Claude
state, and the age key at `~/.config/sops/age/keys.txt` that decrypts your login password. Step 6
copies that key to where the system reads it. Losing it is recoverable but tedious — generate a new
one, `sops updatekeys` against it, re-encrypt and commit; see
[`README.md` → Secrets](../README.md#secrets).

**Your login password** is already in `hosts/secrets.yaml`, encrypted, and shared by every host. To
change it before installing, on the old laptop:

```sh
# Type the new password; copy the $y$... line. -m yescrypt matches NixOS's default.
nix shell nixpkgs#mkpasswd -c mkpasswd -m yescrypt

# Open the encrypted file in $EDITOR, replace the wise_password_hash value, save.
SOPS_AGE_KEY_FILE=~/.config/sops/age/keys.txt \
  nix shell nixpkgs#sops -c sops hosts/secrets.yaml
```

The value is a hash and the file is encrypted at rest, so commit it, through a PR, before the
install: the installer clones `main`.

**What does not come across.** Docker's images and volumes live under `/var/lib/docker` on the old
root, not in `/home`; rebuild what you need. Wifi networks iwd has saved live in `/var/lib/iwd`, so
the first boot needs one re-added.

**Firmware: turn Secure Boot off.** systemd-boot is unsigned, and the laptop ships with Secure Boot
on, so it would refuse to start the installed system. In the firmware setup (F1 at power-on on a
ThinkPad): *Security → Secure Boot → Off*. F12 at power-on is the boot menu for the USB.

## Disk layout

The whole disk is wiped; Windows goes with it. Four partitions, every one labelled, because the
config names devices only by label:

| Partition | Size | Label | Mounted at |
| --- | --- | --- | --- |
| `nvme0n1p1` | 1 GiB | `BOOT` | `/boot` (the ESP) |
| `nvme0n1p2` | 16 GiB | `swap` | swap |
| `nvme0n1p3` | 120 GiB | `nixos` | `/` — the Nix store and Docker's images live here |
| `nvme0n1p4` | the rest | `home` | `/home` |

`/home` is its own partition so a later reinstall can reformat `/` and keep it.

## Install

Boot a recent NixOS installer USB (the minimal ISO is enough) and bring up the network — `nmtui` for
wifi (the installer runs NetworkManager), or plug in ethernet. Find the disk first:

```sh
lsblk -f          # the internal NVMe — expected nvme0n1; be certain before the next step
```

**1. Partition, format and label.** This erases the whole disk.

```sh
parted /dev/nvme0n1 -- mklabel gpt
parted /dev/nvme0n1 -- mkpart ESP fat32 1MiB 1025MiB
parted /dev/nvme0n1 -- set 1 esp on
parted /dev/nvme0n1 -- mkpart swap linux-swap 1025MiB 17409MiB
parted /dev/nvme0n1 -- mkpart root ext4 17409MiB 140289MiB
parted /dev/nvme0n1 -- mkpart home ext4 140289MiB 100%

mkfs.fat  -F32 -n BOOT /dev/nvme0n1p1
mkswap    -L swap      /dev/nvme0n1p2
mkfs.ext4 -L nixos     /dev/nvme0n1p3
mkfs.ext4 -L home      /dev/nvme0n1p4
```

**2. Mount and enable swap** by label, exactly as the config will — all four, and *before*
`nixos-generate-config`, so the generator captures every one:

```sh
mount /dev/disk/by-label/nixos /mnt
mkdir -p /mnt/boot /mnt/home
mount -o umask=0077 /dev/disk/by-label/BOOT /mnt/boot
mount /dev/disk/by-label/home /mnt/home
swapon /dev/disk/by-label/swap
```

**3. Copy your home from the old laptop.** About 47 GB once `~/.cache` (which apps rebuild) is left
out — ethernet on both machines if you can. On the installer, give `root` a password so its SSH
server lets the copy in, and note its address:

```sh
sudo passwd root
ip -brief address
```

On the old laptop, close Brave and Claude Code first so their databases are not copied mid-write,
then push the whole home into the new one:

```sh
rsync -aHAX --numeric-ids --info=progress2 --exclude=/.cache/ \
  ~/ root@<installer-address>:/mnt/home/wise/
```

Re-running it copies only what changed, so an interrupted copy resumes. The files keep uid 1000 and
gid 100, which are `wise` and `users` on the new system — the config pins the uid — so nothing needs
`chown`.

**4. Generate the hardware config:**

```sh
nixos-generate-config --root /mnt
```

This writes `/mnt/etc/nixos/hardware-configuration.nix` for *this* machine's disks and kernel
modules. The repo carries a stand-in for it at `hosts/wise-p14s/hardware-configuration.nix`; the
generated one replaces it. The generated `configuration.nix` is not used — the flake is the
configuration.

**5. Get the flake and put the hardware file in it:**

```sh
nix-shell -p git --run 'git clone https://github.com/tjwise99/WiseOS /mnt/etc/nixos/WiseOS'
cp /mnt/etc/nixos/hardware-configuration.nix \
   /mnt/etc/nixos/WiseOS/hosts/wise-p14s/hardware-configuration.nix
```

Then edit that copy: **reduce every `/dev/disk/by-uuid/…` to its label**,
`/dev/disk/by-label/{nixos,BOOT,home,swap}`. The generator names all four devices by UUID; a
committed UUID fingerprints the machine, and `just check-privacy` rejects it.

The edit leaves the tree dirty, and `nixos-install` prints `warning: Git tree '…' is dirty`. That is
expected: for a local git flake, Nix evaluates the working-tree content of tracked files, so the
edited hardware file is what gets installed.

**6. Place the age key** where the system reads it, `/var/lib/sops-nix/key.txt`, from the home you
just copied:

```sh
mkdir -p /mnt/var/lib/sops-nix
cp /mnt/home/wise/.config/sops/age/keys.txt /mnt/var/lib/sops-nix/key.txt
chmod 600 /mnt/var/lib/sops-nix/key.txt
```

**Prove the key decrypts before you rely on it.** The password hash is consumed once, when
`nixos-install` creates the account, and a wrong key does not fail the install — it silently creates
a *locked* account you only discover at the login screen:

```sh
SOPS_AGE_KEY_FILE=/mnt/var/lib/sops-nix/key.txt \
  nix shell nixpkgs#sops -c sops -d /mnt/etc/nixos/WiseOS/hosts/secrets.yaml
```

That must print `wise_password_hash: $y$…`. If it errors, stop and fix the key.

**7. Install:**

```sh
nixos-install --flake /mnt/etc/nixos/WiseOS#wise-p14s
```

It prompts for a **root** password at the end. That is the `root` account, separate from `wise`; the
`wise` password comes from `hosts/secrets.yaml`.

**Confirm the account is not locked before you reboot.** `nixos-install` exits 0 even if the password
step failed:

```sh
nixos-enter --root /mnt -c 'getent shadow wise' | cut -d: -f2
```

That field must be a `$y$…` hash. If it is `!`, `*` or empty, re-check the decrypt test, then
`nixos-enter --root /mnt -c 'passwd wise'` to set one by hand. A later `nixos-rebuild switch` will
**not** repair it: with `mutableUsers = true` the hash is written only at account creation.

## First boot

Reboot, remove the USB, and log in as `wise`. Prove the secret path did what it claims — decrypted,
and never in the store:

```sh
sudo test -f /run/secrets-for-users/wise_password_hash && echo "decrypted at boot: yes"
grep -rl "$(sudo cat /run/secrets-for-users/wise_password_hash)" /nix/store 2>/dev/null \
  && echo "LEAKED INTO STORE" || echo "not in store: good"
```

**Connect the network.** iwd's saved networks stayed on the old laptop's root:

```sh
iwctl station wlan0 connect <SSID>     # or plug in ethernet
```

`dotfiles-provision` finds `~/dotfiles` and its `~/.dotfiles-provisioned` marker in the copied home,
so it skips the install and only restarts i3. Everything else that lives in your home — SSH keys,
the GitHub login (the keyring unlocks with the same password), the `sops` key — already works.

**Update the firmware.** fwupd is on; a refurbished unit's BIOS and embedded controller are often
behind, and Qualcomm wifi and suspend are where that shows. Lenovo publishes ThinkPad firmware
through LVFS, but check that this model is listed before relying on it. Stay on AC power: a BIOS
update reboots into its flasher.

```sh
fwupdmgr refresh
fwupdmgr get-updates      # lists what LVFS has for this machine, if anything
fwupdmgr update
```

**Commit the hardware file.** The generated file is only in the installer's checkout, and every
later rebuild needs it. `~/code/WiseOS` came across with your home:

```sh
git -C ~/code/WiseOS switch main && git -C ~/code/WiseOS pull
cp /etc/nixos/WiseOS/hosts/wise-p14s/hardware-configuration.nix ~/code/WiseOS/hosts/wise-p14s/
```

Review its diff against the stand-in, run `just verify`, and land it through a PR. From then on,
rebuild from that checkout; with no `#host`, `nixos-rebuild` picks the output named after the
hostname:

```sh
sudo nixos-rebuild switch --flake ~/code/WiseOS
```

`/etc/nixos/WiseOS` has done its job and can be deleted.

## What is only testable here

A VM has no radio and no real GPU, so wifi (Qualcomm, `ath11k`), suspend, the backlight and the
amdgpu display get their first real exercise now. Test them while the installer USB is still to
hand — iterating on a suspend or display problem is far cheaper from there.
