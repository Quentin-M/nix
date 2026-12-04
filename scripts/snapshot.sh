#!/usr/bin/env bash
# Prints every host's evaluated shape as sorted JSON: packages, brews, casks, taps, managed files,
# activation steps, launch agents, defaults domains. Two snapshots diff to what a change does.
#   snapshot.sh <flake-dir>
set -euo pipefail
nix eval --read-only --json --impure --expr '
let
  f = builtins.getFlake (toString '"$(realpath "$1")"');
  names = map (p: p.name);
  hm = u: {
    pkgs = names u.home.packages;
    files = builtins.attrNames u.home.file;
    activation = builtins.attrNames u.home.activation;
    agents = builtins.attrNames (u.launchd.agents or {});
  };
  darwin = n: let
    c = f.darwinConfigurations.${n}.config;
    u = builtins.head (builtins.attrValues c.home-manager.users);
  in
    hm u
    // {
      sys = names c.environment.systemPackages;
      brews = map (b: b.name) c.homebrew.brews;
      casks = map (b: b.name) c.homebrew.casks;
      taps = map (t: t.name) c.homebrew.taps;
      defaults = builtins.attrNames u.targets.darwin.defaults;
    };
in {
  darwin = builtins.mapAttrs (n: _: darwin n) f.darwinConfigurations;
  home = builtins.mapAttrs (n: c: hm c.config) f.homeConfigurations;
}' | jq -S 'walk(if type == "array" then sort else . end)'
