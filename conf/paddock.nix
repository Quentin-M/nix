# paddock on PATH for processes that do not read the zsh alias: agents running a swarm
# coordinator on the host call `paddock swarm ...` from their non-interactive shells.
{
  pkgs,
  workspace,
  ...
}: {
  home.packages = [
    (pkgs.writeShellScriptBin "paddock" ''exec ${workspace}/tools/paddock/src/paddock.sh "$@"'')
  ];
}
