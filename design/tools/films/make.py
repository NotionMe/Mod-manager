"""Makes the README's films: python3 design/tools/films/make.py [library] [loadout] [install]. See design/README.md."""

import os
import subprocess
import sys
import tempfile
from pathlib import Path

import stage

FILMS = ["library", "loadout", "install"]
REPO = Path(__file__).resolve().parents[3]
# A fixed place: Flutter builds the app's native library again for every new HOME.
WORK = Path(tempfile.gettempdir()) / "zenith-readme-films"


def film(name):
    home, shots = WORK / "home", WORK / "shots"
    stage.build(home)
    env = {
        **os.environ,
        "PUB_CACHE": os.environ.get("PUB_CACHE", str(Path.home() / ".pub-cache")),
        # The app writes paths under HOME as ~, so the stage has to be HOME.
        "HOME": str(home),
        "STAGE": str(home),
        "SHOTS": str(shots),
    }
    print(f"{name}: filming", flush=True)
    command = ["flutter", "--suppress-analytics", "test", f"test/readme/{name}_film.dart"]
    run = subprocess.run(command, cwd=REPO / "app", env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    if run.returncode != 0:
        sys.exit(f"{run.stdout}\n{name}: filming failed. If it waited too long, {shots}/stuck.png shows where.")
    print(f"{name}: composing", flush=True)
    out = REPO / "design" / "readme" / f"{name}.webp"
    subprocess.run([sys.executable, Path(__file__).with_name("compose.py"), name, shots, out], check=True)


if __name__ == "__main__":
    names = sys.argv[1:] or FILMS
    if unknown := [name for name in names if name not in FILMS]:
        sys.exit(f"No such film: {', '.join(unknown)}. There are {', '.join(FILMS)}.")
    for name in names:
        film(name)
