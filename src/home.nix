#
# configuration options: https://mynixos.com/home-manager/options
#
{
  pkgs,
  config,
  isPro ? false,
  workspace,
  ...
}: let
  # Repo checkouts, for out-of-store symlinks that apps write back to.
  repo = "${workspace}/infra/nix";
  paddock = "${workspace}/tools/paddock";
  k9sDir =
    if pkgs.stdenv.isDarwin
    then "Library/Application Support/k9s"
    else ".config/k9s";

  inherit (import ../conf/pkgs/homebrew.nix { inherit isPro; }) keepRunning;

  # App settings <-> repo (conf/shell/appsync.py). nixpkgs python3 and git, so it works without Xcode or the
  # Command Line Tools.
  appsync = pkgs.writeShellScriptBin "appsync" ''
    PATH=${pkgs.lib.makeBinPath [pkgs.python3 pkgs.git]}:$PATH exec "${repo}/conf/shell/appsync.py" "$@"
  '';

  shellAliases = import ../conf/shell/aliases.nix {
    inherit workspace;
    inherit (pkgs.stdenv) isDarwin;
  };

  packages = with pkgs; [
    # zsh/starship/zim requirements
    starship
    pandoc
    mdcat
    bat-extras.batman
    bat-extras.batgrep
    bat-extras.batdiff
    bat-extras.batwatch
    bat-extras.prettybat
    choose
    tree-sitter
    zoxide
    doggo  # Replaces unmaintained dogdns
    dust
    hyperfine

    # we like gnu tools
    coreutils # sha256sum, base64, etc
    moreutils # sponge, parallel
    gawk
    gnugrep
    gnumake
    gnused
    gnutar
    curl
    openssl
    unixtools.watch
    viddy # watch with diffs and rewind, aliased to `watch`

    # build tools
    wget

    # shell utilities
    tldr
    fd
    ripgrep
    git
    awscli2
    kubectl
    kubectx
    stern # logs of every matching pod at once, aliased to `kt`

    # nvim nix tooling (neovim itself installed via programs.neovim below)
    nixd
    cachix
    alejandra
    deadnix
    statix

    # k8s / deploy
    kubelogin-oidc # kubectl oidc-login
    kubernetes-helm
    argocd
    skaffold

    # Runtimes / managers
    mise # also provides bun, node, go, terraform (~/.config/mise/config.toml)

    # AI coding agents
    herdr # agent multiplexer, used with Multiplex on Vision Pro (upstream master, see flake.nix)

    # apps
    mtr
    ipcalc
    ipmitool
    htop
    jq
    weechat
    websocat # Wave Link JSON-RPC from Hammerspoon
    # CLI tools (moved from Homebrew)
    yubikey-manager
    gh
    uv
    gnupg
    actionlint
    yt-dlp
    ffmpeg
    vhs
    d2
    graphviz
    tmux
  ] ++ lib.optionals stdenv.isDarwin [
    appsync
    xcodegen # generates Multiplex.xcodeproj
    swiftlint # Multiplex build/lint dependency
  ] ++ lib.optionals (!isPro) [
    wireguard-tools
    ansible
  ] ++ lib.optionals isPro [
    postgresql # psql, pg_dump, pg_restore
    grafana-loki # logcli
    proto
    redis
  ];
in
  with pkgs; {
    imports = [../conf/paddock.nix];

    # Home-manager
    programs.home-manager.enable = true;
    home = {
      stateVersion = "25.11";
      inherit packages;
      sessionPath = ["$HOME/.local/bin" "${workspace}/tmp/go/bin"] ++ lib.optional stdenv.isDarwin "/opt/homebrew/bin";
      sessionVariables = {
        GOPATH = "${workspace}/tmp/go/";
        KUBE_EDITOR = "nvim";
        WEECHAT_HOME = "$HOME/.config/weechat";
        EZA_CONFIG_DIR = "${config.xdg.configHome}/eza"; # macOS default is ~/Library/Application Support
      };

      activation =
        {
          # Git signing key: first available wins; sk keys last since they need a physical touch.
          # The key signs for the personal email and for whatever ~/.config/git/local sets.
          setupGitSigning = config.lib.dag.entryAfter ["linkGeneration"] ''
            for key in "$HOME"/.ssh/id_ed25519 "$HOME"/.ssh/id_rsa "$HOME"/.ssh/id_ed25519_sk*; do
              [[ -f $key && $key != *.pub ]] && break
              key=
            done
            if [[ -n $key ]]; then
              $DRY_RUN_CMD ln -sf "$key" "$HOME/.ssh/git_signing_key"
              principals=quentin@machu.dev
              email=$(${lib.getExe config.programs.git.package} -C / config --global --includes --get user.email || true)
              [[ -n $email && $email != "$principals" ]] && principals+=",$email"
              for pub in "$HOME"/.ssh/id_*.pub; do
                [[ -f $pub ]] && printf '%s %s\n' "$principals" "$(<"$pub")"
              done > "$HOME/.ssh/allowed_signers"
            else
              echo "WARNING: No SSH key found for git signing (looked for id_ed25519, id_rsa, id_ed25519_sk*)"
            fi
          '';

          sshControlDir = config.lib.dag.entryAfter ["writeBoundary"] ''
            $DRY_RUN_CMD mkdir -p -m 700 "$HOME/.ssh/cm"
          '';

          # Herdr agent-state integrations for claude, omp and codex. Idempotent.
          setupHerdrIntegrations = config.lib.dag.entryAfter ["writeBoundary" "installPackages"] ''
            PATH="${config.home.path}/bin:/opt/homebrew/bin:$PATH"
            if command -v herdr &>/dev/null; then
              for agent in claude omp codex; do
                herdr integration status 2>/dev/null | grep -q "^$agent: current" \
                  || $DRY_RUN_CMD herdr integration install "$agent" \
                  || echo "herdr: skipped $agent integration (agent not installed yet), rerun after first launch"
              done
            fi
          '';

          # Herdr app: carries every file of tools/paddock/config/herdr/app into ~/.config/herdr-app, which
          # the app owns otherwise. Linked so the app's writes (zoom, keys) land in the repo; images
          # copied, since the app never loads those through a link. Swapped in by rename and only when
          # different: the app reloads on every change and keeps what it read mid-swap. Its watcher
          # skips link targets: after editing a mod there, `touch -h` its main.js link.
          setupHerdrApp = config.lib.dag.entryAfter ["linkGeneration"] ''
            src=${paddock}/config/herdr/app
            dst=${config.xdg.configHome}/herdr-app
            [[ -L $dst/layouts/my-main.json ]] && known=1 || known=
            # Reversed: themes land before the settings and layouts that name them.
            (cd "$src" && find . -type f | sort -r) | while read -r f; do
              f=''${f#./}
              $DRY_RUN_CMD mkdir -p "$dst/$(dirname "$f")"
              case $f in
                *.svg | *.png)
                  [[ ! -L $dst/$f ]] && cmp -s "$src/$f" "$dst/$f" && continue
                  $DRY_RUN_CMD cp "$src/$f" "$dst/$f.new" ;;
                *)
                  [[ $(readlink "$dst/$f") == "$src/$f" ]] && continue
                  $DRY_RUN_CMD ln -sfn "$src/$f" "$dst/$f.new" ;;
              esac
              $DRY_RUN_CMD mv -f "$dst/$f.new" "$dst/$f"
            done
            # First time on this Mac: show our layout. Later the app remembers the one in use.
            if [[ -z $known && -x $HOME/.local/bin/herdr-app ]]; then
              $DRY_RUN_CMD "$HOME/.local/bin/herdr-app" do layout.switch --name my-main || true
            fi
          '';
        }
        // lib.optionalAttrs stdenv.isDarwin {
          # Three-way merge of every app's settings with the repo: what changed on this Mac lands in the
          # worktree to commit, what a pull brought lands in the apps.
          setupAppSettings = config.lib.dag.entryAfter ["writeBoundary"] ''
            $DRY_RUN_CMD ${lib.getExe appsync} || echo "appsync: an app failed, see above; the switch goes on" >&2
          '';

          # Free Cmd+Space for Alfred: disable Spotlight's "Show Spotlight search" (id 64).
          # -dict-add edits one entry; a plain write would replace every symbolic hotkey.
          disableSpotlightHotkey = config.lib.dag.entryAfter ["writeBoundary"] ''
            $DRY_RUN_CMD /usr/bin/defaults write com.apple.symbolichotkeys AppleSymbolicHotKeys -dict-add 64 \
              '<dict><key>enabled</key><false/><key>value</key><dict><key>parameters</key><array><integer>32</integer><integer>49</integer><integer>1048576</integer></array><key>type</key><string>standard</string></dict></dict>'
            $DRY_RUN_CMD /System/Library/PrivateFrameworks/SystemAdministration.framework/Resources/activateSettings -u
          '';

          # launchd starts these apps (launchd.agents below); other apps' Login Items stay.
          clearLoginItems = config.lib.dag.entryAfter ["setupLaunchAgents"] ''
            $DRY_RUN_CMD /usr/bin/osascript - ${lib.escapeShellArgs (map (app: "/Applications/${app}.app") keepRunning)} <<'APPLESCRIPT'
          on run argv
            tell application "System Events"
              repeat with i from (count of login items) to 1 by -1
                if argv contains (path of login item i) then delete login item i
              end repeat
            end tell
          end run
          APPLESCRIPT
          '';
        };
    };

    # `open -W` attaches to a running app or launches it, and returns when it exits; launchd then runs
    # it again. appsync and conf/shell/macapp.sh unload an app's agent while they need it closed.
    launchd.agents = lib.optionalAttrs stdenv.isDarwin (
      lib.listToAttrs (map (app:
        lib.nameValuePair "keep-${lib.replaceStrings [" "] ["-"] app}" {
          enable = true;
          config = {
            ProgramArguments = ["/usr/bin/open" "-gjW" "/Applications/${app}.app"];
            KeepAlive.PathState."/Applications/${app}.app" = true;
          };
        })
      keepRunning)
      // lib.optionalAttrs isPro {
        paddock-serve = {
          enable = true;
          config = {
            ProgramArguments = ["${paddock}/src/paddock.sh" "serve"];
            EnvironmentVariables.PATH = "${config.home.homeDirectory}/.local/share/mise/shims:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin";
            KeepAlive = true;
            ThrottleInterval = 60;
            StandardOutPath = "${config.home.homeDirectory}/Library/Logs/paddock-serve.log";
            StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/paddock-serve.log";
          };
        };
      }
    );

    # Nix-index with the weekly prebuilt database; `, cmd` runs any nixpkgs binary.
    programs.nix-index.enable = true;
    programs.nix-index-database.comma.enable = true;

    # Catppuccin Mocha for every enabled program it has a port for (bat, delta, zed, btop,
    # k9s, fzf, eza, atuin, lazygit). nvim (AstroNvim), starship and herdr set it
    # in their own config; zsh highlighting is fast-syntax-highlighting (zshrc).
    catppuccin = {
      enable = true;
      flavor = "mocha";
      nvim.enable = false;
      zsh-syntax-highlighting.enable = false;
    };
    xdg.configFile."fsh/catppuccin-mocha.ini".source = "${fetchFromGitHub {
      owner = "catppuccin";
      repo = "zsh-fsh";
      rev = "a9bdf479f8982c4b83b5c5005c8231c6b3352e2a";
      hash = "sha256-WeqvsKXTO3Iham+2dI1QsNZWA8Yv9BHn1BgdlvR8zaw=";
    }}/themes/catppuccin-mocha.ini";

    programs.bat = {
      enable = true;
      config.style = "-numbers";
    };
    # Zed: app + `zed` CLI come from the cask; settings and keymap merge into the mutable JSON files.
    # Theme and icons come from `catppuccin`; Go is built in.
    programs.zed-editor = {
      enable = stdenv.isDarwin;
      package = null;
      extensions = ["nix" "java" "make" "terraform" "zig" "proto"];
      userSettings = lib.importJSON ../conf/zed/settings.json;
      userKeymaps = lib.importJSON ../conf/zed/keymap.json;
    };
    # Tool versions, and a three-day wait on new packages in npm, bun and uv.
    xdg.configFile."mise/config.toml".source = config.lib.file.mkOutOfStoreSymlink "${repo}/conf/mise/config.toml";
    xdg.configFile."uv/uv.toml".text = ''
      exclude-newer = "3 days"
    '';
    home.file.".bunfig.toml".text = ''
      [install]
      minimumReleaseAge = 259200
    '';
    home.file.".npmrc".text = ''
      min-release-age=3
      ignore-scripts=true
    '';
    programs.btop.enable = true;
    programs.k9s.enable = true;
    home.file."${k9sDir}/plugins.yaml".source = ../conf/k9s/plugins.yaml;
    home.file."${k9sDir}/views.yaml".source = ../conf/k9s/views.yaml;
    programs.lazygit.enable = true;
    programs.fzf = {
      enable = true;
      enableZshIntegration = false; # Ctrl-R is atuin's; only FZF_DEFAULT_OPTS colors wanted
    };
    programs.eza = {
      enable = true;
      enableZshIntegration = false; # `ls` alias lives in conf/shell/aliases.nix
    };

    # Atuin: searchable shell history on Ctrl-R, local only (no sync server).
    programs.atuin = {
      enable = true;
      enableZshIntegration = false; # cached in conf/zsh/zshrc
      flags = ["--disable-up-arrow"];
      settings = {
        auto_sync = false;
        update_check = false;
        style = "compact";
        inline_height = 20;
        # Never record commands that carry credentials.
        history_filter = ["(?i)\\w*(key|secret|token)\\w*="];
      };
    };

    # Direnv: per-project env on cd, with cached `use flake`.
    programs.direnv = {
      enable = true;
      enableZshIntegration = false; # cached in conf/zsh/zshrc
      nix-direnv.enable = true;
      config.global.hide_env_diff = true;
    };

    # ZSH
    programs.zsh = {
      enable = true;
      dotDir = "${config.xdg.configHome}/zsh";
      enableCompletion = false;
      history.ignoreAllDups = true;
      sessionVariables = {
        WORKSPACE = workspace;
        TZDIR = "/usr/share/zoneinfo";
      };
      envExtra = builtins.readFile ../conf/zsh/zshenv;
      initContent = builtins.readFile ../conf/zsh/zshrc;
      inherit shellAliases;
    };
    # home-manager's history block runs `mkdir -p "$(dirname "$HISTFILE")"`: two execs per
    # shell (~100ms each under EDR) for a dir that is ZDOTDIR itself.
    home.file."${lib.removePrefix "${config.home.homeDirectory}/" config.programs.zsh.dotDir}/.zshrc".text = lib.mkForce (
      builtins.replaceStrings [''mkdir -p "$(dirname "$HISTFILE")"''] [''[[ -d ''${HISTFILE:h} ]] || mkdir -p ''${HISTFILE:h}'']
      config.programs.zsh.initContent
    );
    xdg.configFile."zsh/.zimrc".source = ../conf/zsh/zimrc;
    xdg.configFile."zsh/.zim/zimfw.zsh".source = "${zimfw}/zimfw.zsh";
    xdg.configFile."starship.toml".source = ../conf/zsh/starship.toml;
    home.file.".hushlogin".text = "";

    # Herdr - out-of-store so its settings UI can write back.
    xdg.configFile."herdr/config.toml".source = config.lib.file.mkOutOfStoreSymlink "${paddock}/config/herdr/config.toml";

    # Git
    programs.git = {
      enable = true;
      # Machine-local settings (work email, review bot) stay out of the repo; Q's own repos still
      # commit as the personal email.
      includes = [
        {path = "~/.config/git/local";}
        {
          condition = "hasconfig:remote.*.url:git@github.com:Quentin-M/**";
          contents.user.email = "quentin@machu.dev";
        }
      ];
      settings =
        {
          merge = {conflictstyle = "diff3";};
          push = {default = "current";};
          fetch = {prune = true;};
          # No fsmonitor: its per-repo daemon never exits, and every agent worktree spawns one.
          core = {untrackedCache = true;};
          rerere = {enabled = true;};
          diff = {algorithm = "histogram";};
          init = {defaultBranch = "main";};
          branch = {sort = "-committerdate";};
          pull = {rebase = true;};
          rebase = {"autosquash" = true;};
          alias = {
            fix = "!git log -n 50 --pretty=format:'%h %s' --no-merges | fzf | choose 0 | xargs -o git commit --fixup";
          };
          "gpg \"ssh\"".allowedSignersFile = "~/.ssh/allowed_signers";
          user = {
            name = "Quentin Machu";
            email = "quentin@machu.dev";
          };
        };
      signing = {
        format = "ssh";
        key = "~/.ssh/git_signing_key";
        signByDefault = true;
      };
      # Hourly prefetch + daily gc/commit-graph for the main workspace repo.
      maintenance = {
        enable = true;
        repositories = [workspace];
      };
      ignores = [
        ".DS_Store"
        ".env"
        "**/.claude/settings.local.json"
      ];
    };

    programs.delta = {
      enable = true;
      enableGitIntegration = true;
      options = {
        navigate = true;
        side-by-side = true;
      };
    };

    # Linux only: macOS uses the 1Password agent (see zshrc).
    services.ssh-agent.enable = stdenv.isLinux;

    # SSH
    programs.ssh = {
      enable = true;
      enableDefaultConfig = false;
      settings = {
        "*" = {
          ControlMaster = "auto";
          # One socket per host hash; the master removes it after ControlPersist idle.
          ControlPath = "~/.ssh/cm/%C";
          ControlPersist = "600";
          AddKeysToAgent = "yes";
          ForwardAgent = true;
          Compression = true;
          ServerAliveInterval = 60;
          ServerAliveCountMax = 3;
          SetEnv = { TERM = "xterm-256color"; };
          LogLevel = "ERROR";
        } // lib.optionalAttrs pkgs.stdenv.isDarwin {
          IdentityAgent = "\"~/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock\"";
        } // lib.optionalAttrs isPro {
          ServerAliveInterval = 900;
          Ciphers = "aes128-ctr,aes192-ctr,aes256-ctr";
          MACs = "hmac-sha1,hmac-sha2-256,hmac-sha2-512";
        };
      };
    };
    home.file.".ssh/config".force = true;

    # AstroNvim: sideloadInitLua prevents home-manager from writing to nvim/init.lua,
    # which would conflict with our out-of-store symlink for the whole .config/nvim dir.
    programs.neovim = {
      enable = true;
      viAlias = true;
      vimAlias = true;
      sideloadInitLua = true;
      withRuby = false;
      withPython3 = false;
      defaultEditor = true;
    };
    home.file.".config/nvim".source = config.lib.file.mkOutOfStoreSymlink "${repo}/conf/nvim";

    # Weechat
    home.file.".config/weechat".source = config.lib.file.mkOutOfStoreSymlink "${repo}/conf/weechat";

    # Hammerspoon (volume keys -> Wave Link)
    home.file.".hammerspoon".source = config.lib.file.mkOutOfStoreSymlink "${repo}/conf/hammerspoon";

    # Privileges.app grants admin before sudo, for make and scripts too (~/.local/bin precedes /usr/bin)
    home.file.".local/bin/sudo" = lib.mkIf isPro { source = config.lib.file.mkOutOfStoreSymlink "${repo}/conf/shell/sudo.sh"; };
  }
