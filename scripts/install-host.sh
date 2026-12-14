#!/usr/bin/env bash
# Install one of this flake's hosts onto a machine booted from the stock NixOS
# installer, from this machine, over SSH:
#
#   1. refuse anything that is not a NixOS installer, then ask before erasing;
#   2. partition with the host's disko layout, and write its hardware file
#      (nixos-generate-config --no-filesystems) into this checkout;
#   3. build the system here, stream it over, place the sops age key and this
#      machine's saved wifi networks, install, and prove the passwords landed;
#   4. copy a home directory into the new /home/wise, unless --no-home, then
#      offer to reboot.
#
# The home goes last so a failed copy leaves an installed system and resumes
# with one rsync rather than a reinstall. --no-home is for a machine that is
# not replacing this one: it starts from an empty home.
#
# Run through `just install-host`; flake.nix packages it with its tools.
set -euo pipefail

usage() {
    cat <<'EOF'
usage: install-host <host> <user@address> [--port N] [--home DIR | --no-home] [--yes]

  <host>          a nixosConfigurations name, e.g. wise-p14s
  <user@address>  the installer, reachable over SSH as root
  --port N        SSH port (default 22)
  --home DIR      home directory to copy in (default: $HOME)
  --no-home       copy no home; the new machine starts from an empty one
  --yes           erase without asking, and leave the reboot to the caller
EOF
    exit 2
}

[ $# -ge 2 ] || usage
host=$1 target=$2
shift 2
port=22 home=$HOME home_given='' no_home='' assume_yes=
while [ $# -gt 0 ]; do
    case $1 in
        --port) port=$2; shift 2 ;;
        --home) [ -n "${2:-}" ] || usage; home=$2 home_given=1; shift 2 ;;
        --no-home) no_home=1; shift ;;
        --yes) assume_yes=1; shift ;;
        *) usage ;;
    esac
done
if [ -n "$no_home" ]; then
    [ -z "$home_given" ] || usage
    home=
fi

repo=$(git rev-parse --show-toplevel)
flake="$repo#$host"
hwfile="$repo/hosts/$host/hardware-configuration.nix"
age_key=${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}
address=${target#*@}

# The installer's host key is new on every boot, so there is nothing to pin.
ssh_opts=(-p "$port" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR)
# shellcheck disable=SC2029 # callers assemble the remote command here on purpose
remote() { ssh "${ssh_opts[@]}" "root@$address" "$@"; }

accent=212
title() { gum style --border rounded --border-foreground "$accent" --padding "0 2" --margin "1 0" "$@"; }
step() { gum style --foreground "$accent" --bold "▸ $*"; }
ok() { gum style --foreground 2 "  ✓ $*"; }
die() { gum style --foreground 1 --bold "✗ $*" >&2; exit 1; }

[ -f "$hwfile" ] || die "no host '$host' in this flake (missing $hwfile)"
[ -f "$age_key" ] || die "no age key at $age_key"
[ -z "$home" ] || [ -d "$home" ] || die "no home directory at $home"

step "Reading $host's disk layout"
disk=$(nix eval --raw "$repo#nixosConfigurations.$host.config.disko.devices.disk.main.device")
ok "$host installs onto $disk"

step "Proving the age key decrypts the login password"
# shellcheck disable=SC2016 # $y$ is yescrypt's literal prefix
hashes=$(SOPS_AGE_KEY_FILE=$age_key sops -d "$repo/hosts/secrets.yaml" | grep -c '^wise_password_hash: \$y\$' || true)
[ "$hashes" = 1 ] || die "the key at $age_key does not decrypt hosts/secrets.yaml"
ok "it does"

step "Looking at the target"
remote true || die "cannot reach root@$address on port $port"
# shellcheck disable=SC2016 # VARIANT_ID expands on the target
remote '. /etc/os-release && [ "${VARIANT_ID:-}" = installer ]' ||
    die "root@$address is not running the NixOS installer — refusing to touch it"
remote "[ -b $disk ]" || die "root@$address has no $disk"
facts=$(remote "
    printf 'machine  %s %s\n' \"\$(cat /sys/class/dmi/id/sys_vendor)\" \"\$(cat /sys/class/dmi/id/product_version)\"
    printf 'memory   %s\n' \"\$(free -h | awk '/^Mem:/ { print \$2 }')\"
    printf 'disk     %s\n' \"\$(lsblk -dno SIZE,MODEL $disk)\"
")
excludes="$repo/scripts/home-copy.exclude"
if [ -n "$home" ]; then
    # A dry run against a path that does not exist sizes exactly what the copy sends.
    home_size=$(rsync -an --stats -h --exclude-from="$excludes" "$home/" /nonexistent/ | grep '^Total file size' | cut -d' ' -f4)
    home_line="home     $home ($home_size, without scripts/home-copy.exclude)"
else
    home_line="home     none copied (--no-home)"
fi

extra=$(mktemp -d)
trap 'rm -rf "$extra"' EXIT
install -D -m 600 "$age_key" "$extra/var/lib/sops-nix/key.txt"

# iwd keeps each saved network as a root-only file named for its SSID. They
# travel in the install's extra files, never through this repo.
wifi=0
if [ -d /var/lib/iwd ]; then
    # One sudo, so one password prompt. Owned by this user here; the install
    # unpacks them as root, modes kept.
    # shellcheck disable=SC2016 # $1 and $2 expand in the sudo shell
    sudo ${SUDO_ASKPASS:+-A} sh -c 'cp -a /var/lib/iwd "$1/var/lib/" && chown -R "$2" "$1/var/lib/iwd"' \
        _ "$extra" "$(id -u):$(id -g)"
    wifi=$(find "$extra/var/lib/iwd" -maxdepth 1 -type f | wc -l)
fi

title "$(gum style --bold "Install $host")" "" "$facts" \
    "$home_line" \
    "wifi     $wifi saved network(s) from this machine" "" \
    "$(gum style --foreground 1 "Everything on $disk will be erased.")"

if [ -z "$assume_yes" ]; then
    typed=$(gum input --placeholder "type $host to erase $disk and install")
    [ "$typed" = "$host" ] || die "not confirmed — nothing was touched"
fi

step "Partitioning $disk and reading the hardware"
nixos-anywhere --flake "$flake" --target-host "root@$address" -p "$port" \
    --phases disko \
    --generate-hardware-config nixos-generate-config "$hwfile"
# nixos-generate-config declares a pkgs argument it never uses, which deadnix
# (and so `just verify`) rejects.
deadnix --edit "$hwfile"
ok "partitioned and mounted at /mnt; hardware written to hosts/$host/hardware-configuration.nix"

step "Building $host here and installing it"
nixos-anywhere --flake "$flake" --target-host "root@$address" -p "$port" \
    --phases install --extra-files "$extra"
ok "installed, with the age key and $wifi wifi network(s)"

step "Checking the accounts got their password"
for account in wise root; do
    hash=$(remote "nixos-enter --root /mnt -c 'getent shadow $account'" | cut -d: -f2)
    # shellcheck disable=SC2016 # $y$ is yescrypt's literal prefix
    case $hash in
        '$y$'*) ok "$account has a password hash" ;;
        *) die "$account's password did not land (shadow field '$hash') — set it with: ssh root@$address nixos-enter --root /mnt -c 'passwd $account'" ;;
    esac
done

if [ -n "$home" ]; then
    step "Copying $home"
    copy=(rsync -aHAX --numeric-ids --info=progress2 --exclude-from="$excludes"
        -e "ssh ${ssh_opts[*]}" "$home/" "root@$address:/mnt/home/wise/")
    "${copy[@]}" || die "the copy stopped; the system is installed, so resume it with: ${copy[*]}"
    ok "home copied"
fi

if [ -n "$assume_yes" ]; then
    ok "installed; not rebooting (--yes leaves that to the caller)"
elif gum confirm "Reboot into $host now?"; then
    remote "nohup sh -c 'sleep 2; reboot' >/dev/null 2>&1 &"
    ok "rebooting"
fi

title "$(gum style --bold "$host is installed")" "" \
    "Pull the USB stick and log in as wise." \
    "Then commit hosts/$host/hardware-configuration.nix from this checkout."
