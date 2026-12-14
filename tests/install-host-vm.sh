#!/usr/bin/env bash
# End to end for `just install-host`, with no hardware. Boots a NixOS installer
# ISO in QEMU on an NVMe disk sized like the P14s's, hands its root this user's
# SSH key through an SMBIOS credential (which the installer's sshd provisions),
# and installs a host into it from a throwaway copy of this checkout with a
# small test home. Then it checks what landed on the disk, boots it, and checks
# the running system over SSH — the copy adds an sshd and this user's key to the
# host, for this test only — and screenshots it.
#
# The test home carries this machine's Home Manager state links, which point
# into a store the new machine does not have, so first activation meets them
# just as it will with a real copied home.
#
# usage: tests/install-host-vm.sh <installer.iso> [host]
# KEEP=1 leaves the VM running and the work directory in place.
# NO_HOME=1 installs with --no-home: nothing is copied.
set -euo pipefail

iso=$(realpath "$1")
host=${2:-wise-p14s}
repo=$(git rev-parse --show-toplevel)
port=2224
work=$(mktemp -d "${TMPDIR:-/tmp}/install-host-vm.XXXX")
pubkey=$(cat "$HOME/.ssh/id_ed25519.pub")
# A unix socket path is capped at 108 bytes, which a work directory can exceed.
qmp="${XDG_RUNTIME_DIR:-/tmp}/install-host-vm-$$.qmp"

cleanup() {
    if [ -z "${KEEP:-}" ]; then
        if [ -f "$work/qemu.pid" ]; then kill "$(cat "$work/qemu.pid")" 2>/dev/null || true; fi
        rm -rf "${work:?}/disk.qcow2" "${work:?}/vars.fd" "${work:?}/repo" "${work:?}/home" "$qmp"
    fi
    echo "work directory: $work"
}
trap cleanup EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok: $*"; }
vm() {
    local user=$1
    shift
    ssh -p "$port" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
        -o ConnectTimeout=2 -o BatchMode=yes "$user@127.0.0.1" "$@"
}
wait_for() {
    for _ in $(seq 120); do
        vm "$1" true 2>/dev/null && return 0
        sleep 5
    done
    fail "no SSH as $1 after 10 minutes"
}

ovmf=$(nix build --no-link --print-out-paths --inputs-from "$repo" nixpkgs#OVMF.fd)
qemu=$(nix build --no-link --print-out-paths --inputs-from "$repo" nixpkgs#qemu_kvm)/bin/qemu-system-x86_64

install -m 644 "$ovmf/FV/OVMF_VARS.fd" "$work/vars.fd"
"${qemu%/*}/qemu-img" create -q -f qcow2 "$work/disk.qcow2" 160G

"$qemu" -enable-kvm -machine q35 -cpu host -m 6144 -smp 4 \
    -drive if=pflash,format=raw,readonly=on,file="$ovmf/FV/OVMF_CODE.fd" \
    -drive if=pflash,format=raw,file="$work/vars.fd" \
    -drive file="$iso",media=cdrom,readonly=on \
    -drive file="$work/disk.qcow2",if=none,id=nvm \
    -device nvme,serial=install-host-test,drive=nvm \
    -nic user,model=virtio-net-pci,hostfwd=tcp:127.0.0.1:$port-:22 \
    -smbios type=11,value=io.systemd.credential.binary:ssh.authorized_keys.root="$(printf '%s\n' "$pubkey" | base64 -w0)" \
    -display none -vga std \
    -qmp unix:"$qmp",server,nowait \
    -daemonize -pidfile "$work/qemu.pid"

mkdir -p "$work/home/.config/test" "$work/home/.cache" "$work/home/dotfiles/.git" "$work/home/.local/state"
echo kept >"$work/home/.config/test/kept"
echo dropped >"$work/home/.cache/dropped"
for state in home-manager nix; do
    if [ -e "$HOME/.local/state/$state" ]; then cp -a "$HOME/.local/state/$state" "$work/home/.local/state/"; fi
done

rsync -a --exclude=/result "$repo/" "$work/repo/"
cat >"$work/repo/hosts/$host/test-access.nix" <<EOF
{
  services.openssh.enable = true;
  users.users.wise.openssh.authorizedKeys.keys = [ "$pubkey" ];
}
EOF
sed -i 's|^  imports = \[$|  imports = [ ./test-access.nix|' "$work/repo/hosts/$host/default.nix"
grep -q test-access.nix "$work/repo/hosts/$host/default.nix" || fail "could not add test access to the host"
git -C "$work/repo" add "hosts/$host/test-access.nix"

echo "waiting for the installer's sshd"
wait_for root

if [ -n "${NO_HOME:-}" ]; then home_args=(--no-home); else home_args=(--home "$work/home"); fi
(cd "$work/repo" && nix run .#install-host -- "$host" root@127.0.0.1 --port "$port" "${home_args[@]}" --yes)

hwfile="$work/repo/hosts/$host/hardware-configuration.nix"
if grep -q -e fileSystems -e by-uuid -e swapDevices "$hwfile"; then fail "the hardware file carries filesystems"; fi
(cd "$work/repo" && nix build --no-link .#checks.x86_64-linux.lint) || fail "the generated hardware file fails the lint check"
pass "hardware file generated without filesystems, lint clean"

if [ -n "${NO_HOME:-}" ]; then
    if vm root test -e /mnt/home/wise/.config/test/kept; then fail "--no-home copied the home"; fi
    pass "no home copied"
else
    [ "$(vm root cat /mnt/home/wise/.config/test/kept)" = kept ] || fail "home file missing"
    if vm root test -e /mnt/home/wise/.cache/dropped; then fail ".cache was copied"; fi
    [ "$(vm root stat -c %u:%g /mnt/home/wise)" = 1000:100 ] || fail "home not owned 1000:100"
    pass "home copied without .cache, owned 1000:100"
fi
[ "$(vm root stat -c %a:%U /mnt/var/lib/sops-nix/key.txt)" = 600:root ] || fail "age key not root 600"
# sudo writes PAM's fingerprint prompts to stdout, so the count is the last line.
want=$(sudo ${SUDO_ASKPASS:+-A} sh -c 'find /var/lib/iwd -maxdepth 1 -type f 2>/dev/null | wc -l' | tail -n 1)
got=$(vm root "find /mnt/var/lib/iwd -maxdepth 1 -type f 2>/dev/null | wc -l")
[ "$want" = "$got" ] || fail "wifi networks: $got on the target, $want here"
pass "age key and $got wifi network(s) placed"

vm root "nohup sh -c 'sleep 2; reboot' >/dev/null 2>&1 &"
sleep 10
echo "waiting for the installed system"
wait_for wise
[ "$(vm wise hostname)" = "$host" ] || fail "booted something other than $host"
state=$(vm wise systemctl is-system-running --wait || true)
if [ "$state" != running ]; then
    for unit in $(vm wise systemctl --failed --no-legend --plain | cut -d' ' -f1); do
        echo "--- $unit" >&2
        vm wise journalctl -b -u "$unit" --no-pager -n 40 >&2 || true
    done
    fail "system is $state"
fi
[ "$(vm wise systemctl show home-manager-wise -p Result --value)" = success ] || fail "home-manager activation failed"
if [ -n "${NO_HOME:-}" ]; then
    vm wise test -d dotfiles/.git || fail "first activation did not clone dotfiles into the empty home"
else
    [ "$(vm wise cat .config/test/kept)" = kept ] || fail "home file missing after boot"
fi
[ "$(vm wise findmnt -no LABEL /home)" = home ] || fail "/home is not the home partition"
pass "booted $host: system running, home-manager activated, home mounted"

sleep 20
shot="$work/booted.png"
printf '%s\n' '{"execute":"qmp_capabilities"}' \
    "{\"execute\":\"screendump\",\"arguments\":{\"filename\":\"$shot\",\"format\":\"png\"}}" |
    nix shell --inputs-from "$repo" nixpkgs#socat -c socat - UNIX-CONNECT:"$qmp" >/dev/null
echo "screenshot: $shot"
