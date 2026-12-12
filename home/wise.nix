{ pkgs, ... }:

# Userland, shared by every host: the Ubuntu WSL box and the NixOS laptops.
# Nothing here may need X, a radio or particular hardware — that belongs in
# hosts/.
#
# home.username and home.homeDirectory are absent on purpose: flake.nix supplies
# them per output, and the NixOS module derives them from users.users.wise.

{
  # Packages only, deliberately.
  #
  # Every dotfile in $HOME is a Dotbot symlink into ~/dotfiles. Home Manager
  # wants to own those same paths and refuses to clobber files it did not
  # create, so the two would contend the moment this file grows a `programs.*`
  # block that writes config. Migrating a path means removing it from
  # profiles/base.conf.yaml in the same change — one at a time, on purpose.
  home.packages = with pkgs; [
    bat
    tree
    htop
    fastfetch
    zenity               # backs SUDO_ASKPASS/SSH_ASKPASS in shell/env.sh

    claude-code

    lazydocker

    # browser driving functionality
    playwright-driver.browsers

    # Precedence against mise's tools is set in dotfiles' README (Toolchain).
    gitleaks
    gh
    jq
    just
    ripgrep
    fzf
    zoxide
    delta
    bitwarden-cli        # bw

    # Only the jupyter* entry points: the jupyter env also ships python and
    # python3, which would give a second interpreter that is not mise's, the one
    # dotfiles installs for mason and scripts.
    (runCommand "jupyter-bin" { } ''
      mkdir -p $out/bin
      ln -s ${jupyter}/bin/jupyter* $out/bin/
    '')

    # ranger and its previews
    ranger
    highlight            # source code
    poppler-utils        # pdftotext
    ueberzugpp           # image preview backend
    imagemagick          # convert
    ffmpegthumbnailer    # video
    mediainfo
    exiftool
    atool                # archive listing
    p7zip                # 7z
    catdoc               # .doc
    odt2txt              # .odt
    xlsx2csv             # .xlsx
  ];

 # Tell Playwright where to find the Nix-bundled browser binaries
  home.sessionVariables = {
    PLAYWRIGHT_BROWSERS_PATH = "${pkgs.playwright-driver.browsers}";
   };

  # The one polkit agent, so every host authenticates root the same way
  # (pkexec): polkit-gnome shows PAM's prompts, which is the fingerprint on a
  # host with a reader and the password elsewhere. The one exception to "no X
  # here": WSL reaches this file and no hosts/ entry, and WSLg supplies the
  # display. It writes its own unit file, which no Dotbot link claims.
  services.polkit-gnome.enable = true;

  # NixOS's session wrapper brings graphical-session.target up before Sway has
  # exported its display, so the agent's first start fails; Sway's
  # sway-session.target starts it again once the display is in the environment.
  systemd.user.services.polkit-gnome.Install.WantedBy = [ "sway-session.target" ];

  programs.home-manager.enable = true;

  # silence the news alerts that pop up when rebuilding
  news.display = "silent";

  # The release whose defaults this config was written against. It is not a
  # version to bump for newness — changing it opts into changed defaults.
  home.stateVersion = "26.05";
}
