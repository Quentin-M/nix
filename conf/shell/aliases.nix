{
  isDarwin,
  workspace,
}:
let
  common = {
    paddock = "${workspace}/tools/paddock/src/paddock.sh"; # sandboxed claude; --omp | --codex | --oc pick another agent
    # Every agent starts through paddock; `command claude` (or `\claude`) reaches the bare binary.
    claude = "paddock";
    omp = "paddock --omp";
    codex = "paddock --codex";
    opencode = "paddock --opencode";
    ls = "eza";
    cd = "z";
    lg = "lazygit";
    rgb = "batgrep";
    man = "batman";
    find = "fd";
    dig = "doggo";
    cat = "bat";
    du = "dust";

    python = "python3";
    d = if isDarwin then "docker" else "sudo docker"; # OrbStack needs no sudo
    s = "sudo";
  };

  darwin = {
    intel = "env /usr/bin/arch -x86_64 /bin/zsh";
    arm = "env /usr/bin/arch -arm64 /bin/zsh";
  };

  linux = {
    sr = "systemctl daemon-reload";
    j = "journalctl";
  };

in
  common // (if isDarwin then darwin else linux)
