# swarm (github.com/STRML/swarm): agent rooms over a loopback Redis.
{
  python3Packages,
  fetchFromGitHub,
}:
python3Packages.buildPythonApplication {
  pname = "swarm";
  version = "0-unstable-2026-12-03";
  pyproject = true;
  src = fetchFromGitHub {
    owner = "STRML";
    repo = "swarm";
    rev = "dc8dcf57ff233be47efd22805b2d416ebee134b4";
    hash = "sha256-X10tx4qiXB3Z3sK8OXzecVUeKhuQuaujymzn5JdexDc=";
  };
  build-system = [python3Packages.setuptools];
  dependencies = with python3Packages; [redis pyyaml textual];
  pythonImportsCheck = ["swarm"];
}
