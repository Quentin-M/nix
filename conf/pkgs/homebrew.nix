{isPro ? false}: let
  common = {
    taps = [
      "multiplex-term/tap"
      "typewhisper/tap"
      "fif7y/tap"
      "beamivalice/tap"
      {
        name = "involvex/youtube-music-cli";
        clone_target = "https://github.com/involvex/youtube-music-cli.git";
      }
    ];
    brews = [
      "multiplex-term/tap/mpx" # binds this machine to the Multiplex app
      "mpv" # playback for the YouTube Music TUIs (ytm-player loads libmpv from /opt/homebrew/lib)
      "involvex/youtube-music-cli/youtube-music-cli" # ymc, YouTube Music TUI
      "beamivalice/tap/sushi" # local model server, the omp `sushi` provider (`paddock serve`)
    ];
    casks = [
      "brave-browser"
      "herdr-app"
      "bettershot"
      "claude"
      "orbstack"
      "zed"
      "postico"
      "1password"
      "1password-cli"
      "alfred" # launcher on Cmd+Space (home.nix)
      "fif7y/tap/dimble" # menu bar manager
      "dockdoor-pro" # Dock replacement
      "stats"
      "keka"
      "bloom" # Finder replacement
      "iina"
      "opendisk" # disk space analyser
      "codex"
      "claude-code@latest"
      "elgato-wave-link"
      "hammerspoon" # volume keys -> Wave Link mix (conf/hammerspoon)
      "focusrite-control" # Scarlett 6i6 2nd gen; focusrite-control-2 only drives 4th gen+
      "typewhisper/tap/typewhisper" # speech-to-text
    ];
    # Login Items, applied by home.nix: exactly this list, anything else is removed.
    loginItems = [
      "/Applications/Alfred 5.app"
      "/Applications/Dimble.app"
      "/Applications/DockDoor Pro.app"
      "/Applications/Hammerspoon.app"
      "/Applications/BetterShot.app"
      "/Applications/Stats.app"
      "/Applications/TypeWhisper.app"
    ];
  };

  home = {
    taps = ["hashicorp/tap"];
    casks = [
      "lulu" # outbound firewall; the work MDM blocks its network extension
      "discord"
      "whatsapp"
      "eddie"
      "hashicorp/tap/hashicorp-vagrant"
      "virtualbox"
    ];
    loginItems = ["/Applications/LuLu.app"];
  };

  pro = {
    brews = [
      "moon" # nixpkgs 26.05 moon 1.41.8 fails to build (sdd 4.1.1 vs newer rustc)
    ];
    casks = [
      "slack"
      "drawio"
      "datagrip"
      "dbeaver-community" # RDS + Athena over IAM (aws-advanced-jdbc-wrapper)
    ];
  };

  profile =
    if isPro
    then pro
    else home;
in
  builtins.mapAttrs (k: v: v ++ profile.${k} or []) common
