# The P14s's disk, as disko lays it out at install and as the system mounts it
# afterwards: one GPT disk, four partitions, each filesystem labelled for a
# human reading lsblk. disko derives fileSystems and swapDevices from this, so
# the hardware file carries none. Priorities fix the on-disk order, which disko
# otherwise sorts by name.
{
  disko.devices.disk.main = {
    type = "disk";
    device = "/dev/nvme0n1";
    content = {
      type = "gpt";
      partitions = {
        ESP = {
          priority = 1;
          size = "1G";
          type = "EF00";
          content = {
            type = "filesystem";
            format = "vfat";
            extraArgs = [ "-n" "BOOT" ];
            mountpoint = "/boot";
            mountOptions = [ "fmask=0077" "dmask=0077" ];
          };
        };
        swap = {
          priority = 2;
          size = "16G";
          content = {
            type = "swap";
            extraArgs = [ "-L" "swap" ];
          };
        };
        root = {
          priority = 3;
          size = "120G";
          content = {
            type = "filesystem";
            format = "ext4";
            extraArgs = [ "-L" "nixos" ];
            mountpoint = "/";
          };
        };
        # Its own partition, so / can be reformatted by hand and /home kept;
        # `just install-host` erases both.
        home = {
          size = "100%";
          content = {
            type = "filesystem";
            format = "ext4";
            extraArgs = [ "-L" "home" ];
            mountpoint = "/home";
          };
        };
      };
    };
  };
}
