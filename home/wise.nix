{ config, lib, pkgs, ... }:

# Everything every machine gets: the Ubuntu WSL box and the NixOS hosts. The
# NixOS hosts add graphical-session.nix and the WSL box adds wsl.nix, chosen by the
# imports in flake.nix. Nothing here may need X, a radio or particular hardware
# — that belongs in hosts/.
#
# home.username and home.homeDirectory are absent on purpose: flake.nix supplies
# them per output, and the NixOS module derives them from users.users.wise.

let
  # ccstatusline is a bundled dist/ with no dependencies, so it is the npm
  # tarball's files run by Nix's node. The version here is the pin.
  ccstatusline = pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "ccstatusline";
    version = "2.2.34";
    src = pkgs.fetchurl {
      url = "https://registry.npmjs.org/ccstatusline/-/ccstatusline-${finalAttrs.version}.tgz";
      hash = "sha256-QFLRn4cDd34K01TxejG6dGa4j8ub8smSllqn401f34E=";
    };
    nativeBuildInputs = [ pkgs.makeWrapper ];
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      mkdir -p $out/lib/ccstatusline
      cp -r dist package.json $out/lib/ccstatusline/
      makeWrapper ${lib.getExe pkgs.nodejs_24} $out/bin/ccstatusline \
        --add-flags $out/lib/ccstatusline/dist/ccstatusline.js
      runHook postInstall
    '';
    meta.mainProgram = "ccstatusline";
  });

  # mise is the upstream static binary, kept at least as new as the newest
  # mise.lock format among projects (WiseKiosk's CI pin is the reference).
  # nixpkgs' mise lags upstream, and a mise older than a project's lock format
  # cannot read that project: `mise install` fails with "unsupported lockfile
  # version" (bump this then), and `mise prune` silently removes its pins.
  mise = pkgs.stdenvNoCC.mkDerivation (finalAttrs: {
    pname = "mise";
    version = "2026.12.5";
    src = pkgs.fetchurl {
      url = "https://github.com/jdx/mise/releases/download/v${finalAttrs.version}/mise-v${finalAttrs.version}-linux-x64-musl";
      hash = "sha256-o8Y2fgUwK7KGUNoZN+oMHzru8lKnS7HfhMscK7Zw4dg=";
    };
    dontUnpack = true;
    installPhase = ''
      runHook preInstall
      install -Dm755 $src $out/bin/mise
      runHook postInstall
    '';
    meta.mainProgram = "mise";
  });

  # nixpkgs' gh-dash with the local patch: the is:blocked filter token, which
  # cannot run server-side (GitHub's search index does not carry issue
  # dependencies), and the switcher without the notifications view.
  gh-dash = pkgs.gh-dash.overrideAttrs (old: {
    patches = (old.patches or [ ]) ++ [ ./gh-dash.patch ];
  });

  # Each link points at the live checkout, so editing a file in ~/dotfiles
  # takes effect at once. Whole directories are linked, never their files: apps
  # write new files into them (skills' trash, theme output, the plugin lock).
  checkout = "${config.home.homeDirectory}/dotfiles";
  link = p: config.lib.file.mkOutOfStoreSymlink "${checkout}/${p}";
in

{
  # The one definition of `link`, for graphical-session.nix and wsl.nix.
  lib.dotfiles.link = link;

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

    # Runtimes. Majors are named so a flake.lock bump cannot change one silently.
    python313            # mason validates requires-python, and some tools need < 3.14
    nodejs_24
    go_1_26
    uv
    neovim
    mise                 # the pinned binary above; only for projects' own pins
    tree-sitter          # the CLI; nvim-treesitter compiles its parsers with it

    # mason.nvim downloads and unpacks tool archives with these, on every host.
    curl
    gnutar
    gzip
    unzip

    ccstatusline
    gh-dash

    gitleaks
    gh
    jq
    just
    ripgrep
    fzf
    zoxide
    starship             # the prompt; zshrc runs its init
    delta
    bitwarden-cli        # bw

    # Only the jupyter* entry points: the jupyter env also ships python and
    # python3, which would give a second interpreter beside python313.
    (runCommand "jupyter-bin" { } ''
      mkdir -p $out/bin
      ln -s ${jupyter}/bin/jupyter* $out/bin/
    '')

    # yazi carries its own previewers (ffmpeg, poppler, 7zz, imagemagick…);
    # images in alacritty go through ueberzugpp.
    yazi
    ueberzugpp
  ];

 # Tell Playwright where to find the Nix-bundled browser binaries
  home.sessionVariables = {
    PLAYWRIGHT_BROWSERS_PATH = "${pkgs.playwright-driver.browsers}";
    GOPATH = "${config.home.homeDirectory}/.local/share/go";
  };

  home.file = {
    ".profile".source = link "shell/profile";
    ".zshenv".source = link "zsh/zshenv";
    ".zshrc".source = link "zsh/zshrc";
    ".gitconfig".source = link "git/gitconfig";
    ".local/bin/clip".source = link "bin/clip";
    ".local/bin/claude-spawn".source = link "bin/claude-spawn";

    # ~/.claude also holds projects/, history.jsonl and caches, so its children
    # are linked one by one.
    ".claude/CLAUDE.md".source = link "claude/CLAUDE.md";
    ".claude/agents".source = link "claude/agents";
    ".claude/skills".source = link "claude/skills";
    ".claude/commands".source = link "claude/commands";
    ".claude/mods".source = link "claude/mods";
    ".claude/reviews".source = link "claude/reviews";

    # The startup file only: profile_default also holds history.sqlite and
    # security/.
    ".ipython/profile_default/startup/00-debugpy.py".source = link "ipython/startup/00-debugpy.py";
  };

  xdg.configFile = {
    "git/ignore".source = link "git/ignore";
    "git/hooks/pre-commit".source = link "git/hooks/pre-commit";

    # config.yml only: hosts.yml beside it holds the account and token.
    "gh/config.yml".source = link "gh/config.yml";
    "gh-dash/config.yml".source = link "gh-dash/config.yml";

    "htop".source = link "htop";
    "starship.toml".source = link "starship/starship.toml";
    "ccstatusline".source = link "ccstatusline";
    "nvim".source = link "nvim";
  };

  xdg.dataFile = {
    # gh runs the extension at extensions/<name>/<name>. programs.gh.extensions
    # would do this, but only with programs.gh on, which writes its own
    # gh/config.yml over the linked one. force replaces the binary a
    # `gh extension install` left there.
    "gh/extensions/gh-dash/gh-dash" = {
      source = "${gh-dash}/bin/gh-dash";
      force = true;
    };

    # One path on every host for zshrc to read the plugins from.
    "zsh/plugins".source = pkgs.linkFarm "zsh-plugins" [
      { name = "zsh-autosuggestions"; path = "${pkgs.zsh-autosuggestions}/share/zsh-autosuggestions"; }
      { name = "zsh-history-substring-search"; path = "${pkgs.zsh-history-substring-search}/share/zsh-history-substring-search"; }
      { name = "zsh-syntax-highlighting"; path = "${pkgs.zsh-syntax-highlighting}/share/zsh-syntax-highlighting"; }
      { name = "zsh-completions"; path = "${pkgs.zsh-completions}/share/zsh/site-functions"; }
    ];
  };

  systemd.user.services.dotfiles-sync = {
    Unit = {
      Description = "Sync the dotfiles repo with origin";
      After = [ "network-online.target" ];
    };
    Service = {
      Type = "oneshot";
      ExecStart = "%h/dotfiles/tools/sync.sh";
    };
  };

  # OnCalendar rather than OnUnitActiveSec: Persistent= only catches up missed
  # runs for calendar timers, which is what a laptop that is often closed needs.
  systemd.user.timers.dotfiles-sync = {
    Unit.Description = "Sync the dotfiles repo every 20 minutes";
    Timer = {
      OnCalendar = "*:0/20";
      Persistent = true;
    };
    Install.WantedBy = [ "timers.target" ];
  };

  # Ages out stale Claude Code scratch so the RAM-backed /tmp does not fill.
  # %U is the numeric uid, which differs between the NixOS hosts and the WSL user.
  systemd.user.tmpfiles.rules = [ "e /tmp/claude-%U - - - am:3d" ];

  # The one polkit agent, so every host authenticates root the same way
  # (pkexec): polkit-gnome shows PAM's prompts, which is the fingerprint on a
  # host with a reader and the password elsewhere. The one exception to "no X
  # here": WSL reaches this file and no hosts/ entry, and WSLg supplies the
  # display.
  services.polkit-gnome.enable = true;

  programs.home-manager.enable = true;

  # The checkout every link points into. Cloned over HTTPS because a fresh
  # machine has no SSH keys, with an SSH push URL on that clone so
  # tools/sync.sh can push once a key exists. A failed clone, such as an
  # offline first boot, warns and leaves activation to finish; the next
  # activation tries again.
  home.activation.cloneDotfiles = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    if [ ! -d "${checkout}/.git" ]; then
      if run ${lib.getExe' pkgs.coreutils "timeout"} 60 ${lib.getExe pkgs.git} \
          clone https://github.com/tjwise99/dotfiles.git "${checkout}"; then
        run ${lib.getExe pkgs.git} -C "${checkout}" \
          remote set-url --push origin git@github.com:tjwise99/dotfiles.git
      else
        warnEcho "dotfiles clone failed; the links dangle until the next activation clones it"
      fi
    fi
  '';

  # Claude Code's /config writes settings.json and cannot save it through a
  # home.file link, which resolves via the read-only store, so this one link
  # points straight at the checkout.
  home.activation.claudeSettings = lib.hm.dag.entryAfter [ "linkGeneration" ] ''
    target="$HOME/.claude/settings.json"
    if [ -e "$target" ] && [ ! -L "$target" ]; then
      warnEcho "$target is a regular file, not linked; move it aside and re-run activation"
    else
      run mkdir -p "$HOME/.claude"
      run ln -sfn "${checkout}/claude/settings.json" "$target"
    fi
  '';

  # silence the news alerts that pop up when rebuilding
  news.display = "silent";

  # The release whose defaults this config was written against. It is not a
  # version to bump for newness — changing it opts into changed defaults.
  home.stateVersion = "26.05";
}
