{ config, lib, pkgs, ... }:

# The WSL box only: the always-on Claude lead session. That host has no desktop
# session to start a terminal from, so a user unit starts one in tmux at boot.
# Linger, which lets the user manager start at boot with no login, needs root
# and stays a step of the bootstrap.

{
  home.packages = [ pkgs.tmux ];

  # `nh home switch -c wsl` rebuilds from the checkout with a package diff; -c
  # because the output is named for the host, not the user.
  programs.nh = {
    enable = true;
    flake = "${config.home.homeDirectory}/code/WiseOS";
  };

  systemd.user.services.claude-lead = {
    Unit.Description = "Always-on Claude Code lead session in tmux";
    Service = {
      Type = "oneshot";
      RemainAfterExit = true;
      # The user manager's PATH holds neither ~/.local/bin nor the Nix profile,
      # so the script and the tmux it runs are named by path.
      Environment = "PATH=${lib.makeBinPath [ pkgs.tmux ]}:/usr/bin:/bin";
      # A folder of its own, not ~: Claude Code never saves workspace trust for
      # the home directory.
      ExecStartPre = "/bin/mkdir -p %h/claude-lead";
      ExecStart = "%h/.local/bin/claude-spawn %h/claude-lead wsl-lead-dispatcher";
      # Stopping the unit ends the lead session only. The leading - ignores a
      # session already gone.
      ExecStop = "-${lib.getExe pkgs.tmux} kill-session -t =wsl-lead-dispatcher";
      # tmux forks its server out of ExecStart, into this unit's cgroup. The
      # default KillMode would take the server, and every other session on it,
      # down with the unit on stop.
      KillMode = "process";
    };
    Install.WantedBy = [ "default.target" ];
  };
}
