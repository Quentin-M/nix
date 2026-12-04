{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-26.05-darwin";
    nixdarwin = {
      url = "github:nix-darwin/nix-darwin/nix-darwin-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    homemanager = {
      url = "github:nix-community/home-manager/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    nix-index-database = {
      url = "github:nix-community/nix-index-database";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Catppuccin Mocha across home-manager programs (src/home.nix `catppuccin`).
    catppuccin = {
      url = "github:catppuccin/nix/release-26.05";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    # Upstream master for the Vision Pro (Multiplex) color-reply fix (herdrdev/herdr#5017),
    # unreleased after v0.9.3. Pin to the next release tag once it ships.
    herdr = {
      url = "github:herdrdev/herdr";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs = inputs: let
    # Our packages, one dir each under pkgs/. paddock's sandboxes apply this same overlay to their own nixpkgs through a `# input` line in their devenv.nix.
    overlay = final: prev:
      prev.lib.packagesFromDirectoryRecursive {
        inherit (final) callPackage;
        directory = ./pkgs;
      };

    pkgsFor = system:
      import inputs.nixpkgs {
        inherit system;
        overlays = [
          overlay
          inputs.herdr.overlays.default
          # macOS 27 dyld rejects nixpkgs' libffi-trampolines.dylib ("seg_count exceeds number of
          # segments"), so cachix aborts on its first ffi closure. Apple's /usr/lib/libffi.dylib loads.
          (final: prev:
            prev.lib.optionalAttrs prev.stdenv.hostPlatform.isDarwin {
              cachix = prev.runCommand "cachix-${prev.cachix.version}" {
                nativeBuildInputs = [prev.cctools prev.darwin.sigtool];
                meta.mainProgram = "cachix";
              } ''
                cp -r ${prev.lib.getBin prev.cachix} $out
                chmod -R u+w $out
                ffi=$(otool -L $out/bin/cachix | awk '/libffi/ {print $1}')
                install_name_tool -change "$ffi" /usr/lib/libffi.dylib $out/bin/cachix
                codesign -f -s - $out/bin/cachix
              '';
            })
        ];
        config.allowUnfree = true;
      };

    homeModules = [
      inputs.nix-index-database.homeModules.default
      inputs.catppuccin.homeModules.catppuccin
      ./src/home.nix
    ];

    darwin = {
      user,
      workspace,
      isPro ? false,
    }: let
      pkgs = pkgsFor "aarch64-darwin";
    in
      inputs.nixdarwin.lib.darwinSystem {
        specialArgs = {inherit user isPro;};
        modules = [
          # `darwinConfigurations.<user>.pkgs` is what `make nix-push` builds from.
          {nixpkgs.pkgs = pkgs;}
          ./src/darwin.nix
          inputs.homemanager.darwinModules.home-manager
          {
            home-manager = {
              useGlobalPkgs = true;
              useUserPackages = true;
              backupFileExtension = "backup";
              extraSpecialArgs = {inherit isPro workspace;};
              users.${user}.imports = homeModules;
            };
            users.users.${user}.home = "/Users/${user}"; # https://github.com/nix-community/home-manager/issues/4026
          }
        ];
      };

    linux = {
      user,
      system,
      workspace,
    }:
      inputs.homemanager.lib.homeManagerConfiguration {
        pkgs = pkgsFor system;
        extraSpecialArgs = {
          inherit workspace;
          isPro = false;
        };
        modules =
          homeModules
          ++ [
            {
              home.username = user;
              home.homeDirectory = "/home/${user}";
            }
          ];
      };
  in {
    overlays.default = overlay;

    # Keyed by user, dots as dashes: darwin-rebuild's #attr takes neither dots nor quotes.
    darwinConfigurations = {
      mentalow = darwin {
        user = "mentalow";
        workspace = "/Users/mentalow/workspace";
      };
      quentin-machu-ext = darwin {
        user = "quentin.machu-ext";
        isPro = true;
        workspace = "/Users/quentin.machu-ext/Workspace/q";
      };
      qmachu = darwin {
        user = "qmachu";
        isPro = true;
        workspace = "/Users/qmachu/Workspace/q";
      };
    };
    homeConfigurations = {
      vagrant = linux {
        user = "vagrant";
        system = "aarch64-linux";
        workspace = "/home/vagrant/workspace";
      };
      mentalow = linux {
        user = "mentalow";
        system = "x86_64-linux";
        workspace = "/home/mentalow/workspace";
      };
    };
  };
}
