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
  # Same commit as tools/paddock config/devenv.nix builds for the sandbox. Bump both together.
  swarm = pkgs.python3Packages.buildPythonApplication {
    pname = "swarm";
    version = "0-unstable-2026-12-03";
    pyproject = true;
    src = pkgs.fetchFromGitHub {
      owner = "STRML";
      repo = "swarm";
      rev = "dc8dcf57ff233be47efd22805b2d416ebee134b4";
      hash = "sha256-X10tx4qiXB3Z3sK8OXzecVUeKhuQuaujymzn5JdexDc=";
    };
    build-system = [pkgs.python3Packages.setuptools];
    dependencies = with pkgs.python3Packages; [redis pyyaml textual];
    pythonImportsCheck = ["swarm"];
  };
  redisDir = "${config.xdg.stateHome}/swarm-redis";
in {
  home.packages = [
    swarm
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
