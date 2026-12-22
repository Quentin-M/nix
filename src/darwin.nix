#
# All nix-darwin options: https://mynixos.com/nix-darwin/options/system.defaults
#
{
  pkgs,
  user,
  isPro,
  ...
}: let
  hb = import ../conf/pkgs/homebrew.nix { inherit isPro; };
in {
  # Nix Daemon & Nix auto-update.
  # We use Determinate Nix installer instead of nix-darwin's management.
  # Custom nix settings live in /etc/nix/nix.custom.conf, managed below.
  nix.enable = false;
  environment.etc."nix/nix.custom.conf" = {
    # Hash of the stock file written by the Determinate installer, so nix-darwin may replace it.
    knownSha256Hashes = ["3bd68ef979a42070a44f8d82c205cfd8e8cca425d91253ec2c10a88179bb34aa"];
    text = ''
      # quentin-m: our herdr builds, pushed by `make nix-push`
      extra-substituters = https://nix-community.cachix.org https://quentin-m.cachix.org
      extra-trusted-public-keys = nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWHvwqA7tdQ= quentin-m.cachix.org-1:BksQHQGmN1V3s3OJ7s2Sj6NanWwxeVkiaxZKKtbBpUw=
    '';
  };

  system = {
    stateVersion = 4;
    primaryUser = user;
  };

  # Fonts
  fonts.packages = with pkgs; [meslo-lgs-nf];

  # Move externally written shell rc files (IT, Nix installer) aside so activation never aborts on them.
  # Machine-local exports go in /etc/zshenv.local and /etc/bash.local, which the nix-darwin ones source.
  system.activationScripts.preActivation.text = ''
    for f in zshenv zshrc bashrc; do
      if [[ -e /etc/$f && $(readlink /etc/$f) != /etc/static/$f ]]; then
        mv /etc/$f "/etc/$f.before-nix-darwin.$(date +%s)"
      fi
    done
  '';

  # System packages.
  environment.systemPackages = with pkgs; [
    pinentry_mac # yubikey PIN UI
  ];

  # Homebrew
  homebrew = {
    enable = true;
    inherit (hb) taps brews casks;
    masApps = {};
    prefix = "/opt/homebrew";

    # Brew holds only what conf/pkgs/homebrew.nix lists; anything else is zapped.
    onActivation.cleanup = "zap";
    global.autoUpdate = false;
  };

  # Darwin fun
  system.defaults = {
    # Dock
    dock = {
      autohide = true;
      mru-spaces = false;
      orientation = "bottom";
      showhidden = false;
      show-recents = true;
    };

    # Finder
    finder = {
      AppleShowAllFiles = true;
      AppleShowAllExtensions = true;
      QuitMenuItem = true;
      CreateDesktop = false;
      ShowPathbar = true;
      ShowStatusBar = true;
      FXPreferredViewStyle = "icnv";
      FXEnableExtensionChangeWarning = false;
    };

    # Finder default icon view arranged by name (folders with a .DS_Store keep their own)
    CustomUserPreferences."com.apple.finder".FK_StandardViewSettings.IconViewSettings.arrangeBy = "name";

    # Trackpad
    trackpad = {
      Clicking = true;
      TrackpadRightClick = true;
      TrackpadThreeFingerDrag = true;
    };
    NSGlobalDomain = {
      "com.apple.swipescrolldirection" = false;
      KeyRepeat = 2;
      InitialKeyRepeat = 15;
      ApplePressAndHoldEnabled = false; # held keys repeat (nvim hjkl)
      # Curly quotes and long dashes break pasted commands.
      NSAutomaticQuoteSubstitutionEnabled = false;
      NSAutomaticDashSubstitutionEnabled = false;
    };
    screencapture.location = "~/Downloads";

    # Fn alone belongs to Muesli (push to talk); emoji stay on Fn+E and Ctrl+Cmd+Space.
    hitoolbox.AppleFnUsageType = "Do Nothing";

    # Hide date/time - we use Stats' date/time instead
    menuExtraClock = {
      IsAnalog = true;
      ShowDate = 2;
    };
  };

  # TouchID for sudo, including inside herdr (reattach)
  security.pam.services.sudo_local = {
    touchIdAuth = true;
    reattach = true;
  };

  # The Alfred caffeinate workflow runs without a tty, so it cannot prompt: it may flip
  # disablesleep (sleep on display unplug and lid close) and nothing else.
  security.sudo.extraConfig = ''
    ${user} ALL=(root) NOPASSWD: /usr/bin/pmset -a disablesleep 0, /usr/bin/pmset -a disablesleep 1
  '';

  # Also set in home.nix; here it makes nix-darwin write /etc/zshenv to load the environment.
  # Zim's completion module owns compinit; the global one in /etc/zshrc makes it warn.
  # Starship owns the prompt; the default `promptinit; prompt suse` only costs startup time.
  programs.zsh = {
    enable = true;
    enableCompletion = false;
    enableBashCompletion = false;
    promptInit = "";
  };
}
