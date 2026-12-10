#!/usr/bin/env bash
# End to end for `just install-host`, with no hardware: boot a NixOS installer
# ISO in QEMU on an NVMe disk sized like the P14s's, hand its root this user's
# SSH key through an SMBIOS credential (which the installer's sshd provisions),
# install a host into it from a throwaway copy of this checkout with a small
# test home, then let it boot the installed disk and screenshot the result.
#
# usage: tests/install-host-vm.sh <installer.iso> [host]
# KEEP=1 leaves the VM running and the work directory in place.
set -euo pipefail

iso=$(realpath "$1")
host=${2:-wise-p14s}
repo=$(git rev-parse --show-toplevel)
pin=$(bash "$repo/scripts/nixpkgs-pin.sh")
port=2224
work=$(mktemp -d "${TMPDIR:-/tmp}/install-host-vm.XXXX")
pubkey=$(cat "$HOME/.ssh/id_ed25519.pub")
# A unix socket path is capped at 108 bytes, which a work directory can exceed.
qmp="${XDG_RUNTIME_DIR:-/tmp}/install-host-vm-$$.qmp"

cleanup() {
    if [ -z "${KEEP:-}" ]; then
        [ -f "$work/qemu.pid" ] && kill "$(cat "$work/qemu.pid")" 2>/dev/null || true
        rm -rf "$work/disk.qcow2" "$work/vars.fd" "$work/repo" "$work/home" "$qmp"
    fi
    echo "work directory: $work"
}
trap cleanup EXIT

ovmf=$(nix build --no-link --print-out-paths "$pin#OVMF.fd")
qemu=$(nix build --no-link --print-out-paths "$pin#qemu_kvm")/bin/qemu-system-x86_64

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

echo "waiting for the installer's sshd"
for _ in $(seq 120); do
    ssh -p "$port" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
        -o ConnectTimeout=2 -o BatchMode=yes root@127.0.0.1 true 2>/dev/null && break
    sleep 5
done

mkdir -p "$work/home/.config/test" "$work/home/.cache"
echo kept >"$work/home/.config/test/kept"
echo dropped >"$work/home/.cache/dropped"

rsync -a --exclude=/result "$repo/" "$work/repo/"
(cd "$work/repo" && nix run .#install-host -- "$host" root@127.0.0.1 --port "$port" --home "$work/home" --yes)

hwfile="$work/repo/hosts/$host/hardware-configuration.nix"
if grep -q -e 'fileSystems' -e 'by-uuid' -e 'swapDevices' "$hwfile"; then
    echo "FAIL: generated hardware file carries filesystems" >&2
    exit 1
fi
echo "ok: hardware file generated without filesystems"

echo "waiting for the installed system to boot"
sleep 90
shot="$work/booted.png"
printf '%s\n' '{"execute":"qmp_capabilities"}' \
    "{\"execute\":\"screendump\",\"arguments\":{\"filename\":\"$shot\",\"format\":\"png\"}}" |
    nix shell "$pin#socat" -c socat - UNIX-CONNECT:"$qmp" >/dev/null
echo "screenshot: $shot"
