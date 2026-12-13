{ config, pkgs, ... }:

# Links for a machine with a screen: every NixOS host imports this, the WSL box does
# not. The configs are whole directories so a new script dropped into one is
# picked up without touching this file; the cost is that generated output lands
# in the dotfiles checkout too, which its .gitignore and theme/README.md cover.

let
  inherit (config.lib.dotfiles) link;
in

{
  home.packages = with pkgs; [
    vscode.fhs
    brave
    discord
    opencloud-desktop

    # Desktop — derived from the exec targets in dotfiles/sway/config
    alacritty
    waybar
    swayidle
    hyprlock
    grim
    rofi
    dunst
    slurp
    wl-clipboard
    wiremix
    brightnessctl
    playerctl
    batsignal
    impala
    bluetui
    libnotify
    pulseaudio
  ];

  xdg.configFile = {
    "theme".source = link "theme";
    "waybar".source = link "waybar";
    "sway".source = link "sway";
    "hypr".source = link "hypr";

    # zsh/zshrc sources this when the file is there, so the WSL box gets the
    # same zshrc and never finds it.
    "zsh/x.zsh".source = link "zsh/zshrc.x";
  };
}
