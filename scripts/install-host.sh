#!/usr/bin/env bash
# Install one of this flake's hosts onto a machine booted from the stock NixOS
# installer, from this machine, over SSH:
#
#   1. partition with the host's disko layout, and write its hardware file
#      (nixos-generate-config --no-filesystems) into this checkout;
#   2. copy a home directory into the new /home/wise;
#   3. build the system here, stream it over, place the sops age key, install;
#   4. prove the account got its password, then reboot.
#
# Run through `just install-host`; flake.nix packages it with its tools.
set -euo pipefail

usage() {
    cat <<'EOF'
usage: install-host <host> <user@address> [--port N] [--home DIR] [--yes]

  <host>          a nixosConfigurations name, e.g. wise-p14s
  <user@address>  the installer, reachable over SSH as root
  --port N        SSH port (default 22)
  --home DIR      home directory to copy in (default: $HOME)
  --yes           do not ask before erasing the disk or rebooting
EOF
    exit 2
}

[ $# -ge 2 ] || usage
host=$1 target=$2
shift 2
port=22 home=$HOME assume_yes=
while [ $# -gt 0 ]; do
    case $1 in
        --port) port=$2; shift 2 ;;
        --home) home=$2; shift 2 ;;
        --yes) assume_yes=1; shift ;;
        *) usage ;;
    esac
done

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
[ -d "$home" ] || die "no home directory at $home"

step "Reading $host's disk layout"
disk=$(nix eval --raw "$repo#nixosConfigurations.$host.config.disko.devices.disk.main.device")
ok "$host installs onto $disk"

step "Proving the age key decrypts the login password"
# shellcheck disable=SC2016 # $y$ is yescrypt's literal prefix
hashes=$(SOPS_AGE_KEY_FILE=$age_key sops -d "$repo/hosts/secrets.yaml" | grep -c '^wise_password_hash: \$y\$' || true)
[ "$hashes" = 1 ] || die "the key at $age_key does not decrypt hosts/secrets.yaml"
ok "it does"

step "Looking at the target"
facts=$(remote "
    printf 'machine  %s %s\n' \"\$(cat /sys/class/dmi/id/sys_vendor)\" \"\$(cat /sys/class/dmi/id/product_version)\"
    printf 'memory   %s\n' \"\$(free -h | awk '/^Mem:/ { print \$2 }')\"
    lsblk -dno NAME,SIZE,MODEL $disk | awk '{ printf \"disk     /dev/%s\", \$1; \$1 = \"\"; print }'
") || die "cannot reach root@$address on port $port, or $disk is not there"
home_size=$(du -sh --exclude=./.cache "$home" | cut -f1)

title "$(gum style --bold "Install $host")" "" "$facts" "home     $home ($home_size, without .cache)" "" \
    "$(gum style --foreground 1 "Everything on $disk will be erased.")"

if [ -z "$assume_yes" ]; then
    typed=$(gum input --placeholder "type $host to erase $disk and install")
    [ "$typed" = "$host" ] || die "not confirmed — nothing was touched"
fi

step "Partitioning $disk and reading the hardware"
nixos-anywhere --flake "$flake" --target-host "root@$address" -p "$port" \
    --phases kexec,disko \
    --generate-hardware-config nixos-generate-config "$hwfile"
ok "partitioned and mounted at /mnt; hardware written to hosts/$host/hardware-configuration.nix"

step "Copying $home"
rsync -aHAX --numeric-ids --info=progress2 --exclude=/.cache/ \
    -e "ssh ${ssh_opts[*]}" "$home/" "root@$address:/mnt/home/wise/"
ok "home copied"

extra=$(mktemp -d)
trap 'rm -rf "$extra"' EXIT
install -D -m 600 "$age_key" "$extra/var/lib/sops-nix/key.txt"

step "Building $host here and installing it"
nixos-anywhere --flake "$flake" --target-host "root@$address" -p "$port" \
    --phases install --extra-files "$extra"
ok "installed"

step "Checking the account got its password"
hash=$(remote "nixos-enter --root /mnt -c 'getent shadow wise'" | cut -d: -f2)
# shellcheck disable=SC2016 # $y$ is yescrypt's literal prefix
case $hash in
    '$y$'*) ok "wise has a password hash" ;;
    *) die "wise's password did not land (shadow field '$hash') — fix it with: ssh root@$address nixos-enter --root /mnt -c 'passwd wise'" ;;
esac

if [ -n "$assume_yes" ] || gum confirm "Reboot into $host now?"; then
    remote "nohup sh -c 'sleep 2; reboot' >/dev/null 2>&1 &"
    ok "rebooting"
fi

title "$(gum style --bold "$host is installed")" "" \
    "Pull the USB stick and log in as wise." \
    "Then commit hosts/$host/hardware-configuration.nix from this checkout."
