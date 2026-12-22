{isPro ? false}: let
  common = {
    taps = [
      "multiplex-term/tap"
      "fif7y/tap"
      "beamivalice/tap"
    ];
    brews = [
      "multiplex-term/tap/mpx" # binds this machine to the Multiplex app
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
    ];
    # Started at login and restarted whenever they exit: one launchd agent each (home.nix).
    keepRunning = [
      "Alfred 5"
      "BetterShot"
      "Bloom"
      "Dimble"
      "DockDoor Pro"
      "Hammerspoon"
      "Muesli"
      "Stats"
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
    keepRunning = ["LuLu"];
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
