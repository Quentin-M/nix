# swarm (github.com/STRML/swarm): agent rooms over a loopback Redis, and the workers it spawns.
# Everything else lives in tools/paddock; skills/STRML.md lists it. To retire: delete this file and
# its import in src/home.nix, then follow that list.
{
  pkgs,
  lib,
  config,
  workspace,
  ...
}: let
  paddock = "${workspace}/tools/paddock";
  redisDir = "${config.xdg.stateHome}/swarm-redis";
in {
  home.packages = [
    pkgs.swarm
    # Seats launch workers as `paddock`, which is only a zsh alias elsewhere.
    (pkgs.writeShellScriptBin "paddock" ''exec ${paddock}/src/paddock.sh "$@"'')
  ];

  xdg.configFile."swarm/config.yaml".source = config.lib.file.mkOutOfStoreSymlink "${paddock}/config/swarm.yaml";

  # Loopback only; rooms and their archive persist across reboots.
  launchd.agents.swarm-redis = lib.mkIf pkgs.stdenv.isDarwin {
    enable = true;
    config = {
      ProgramArguments = [
        "/bin/sh"
        "-c"
        ''mkdir -p "${redisDir}" && exec ${pkgs.redis}/bin/redis-server --bind 127.0.0.1 --port 6379 --dir "${redisDir}" --appendonly yes --save ""''
      ];
      RunAtLoad = true;
      KeepAlive = true;
      StandardErrorPath = "${redisDir}.log";
      StandardOutPath = "${redisDir}.log";
    };
  };
}
