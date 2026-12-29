"""Builds the home folder the films are played in: a copy of the dev library, a ZZMI folder, settings and loadouts."""

import json
import os
import shutil
import sys
from pathlib import Path

DEV_LIBRARY = Path.home() / ".local/share/zenith-dev/library"

# The mods in the films: their folder in the dev library, and the name they get on screen.
MODS = {
    "Alice": "Himekaji Alice",
    "Alice - Sky Scroll": "Sky Scroll Alice",
    "alice_-_lolita_-_merged": "Alice Lolita",
    "Belle Tired Cutie Makeup": "Tired Cutie Makeup",
    "BelleCozyPilot3.0 ~ Aotanist": "Belle Cozy Pilot",
    "Burnice - Chess Queen": "Chess Queen Burnice",
    "burnice_blueberry_candy": "Blueberry Candy Burnice",
    "CissiaHatMod": "Cissia Hat",
    "Hamster's Alice": "Hamster's Alice",
    "Hamster's Miyabi": "Hamster's Miyabi",
    "Lady_Claude_01_Eldreda_v1.1.5": "Lady Claude Eldreda",
    "MiyabiSakura": "Sakura Miyabi",
    "Mushr00m's Burnice": "Mushr00m's Burnice",
    "Puppeteer Maiden Rina": "Puppeteer Maiden Rina",
    "RCHatmodMod": "Rippling Cerulean Hat",
    "sixth streetwear belle -veritas921": "Sixth Streetwear Belle",
    "StarlightNightBilly": "Starlight Knight Billy",
    "StrikeTeam6Miyabi": "Strike Team 6 Miyabi",
    "SunBringer_NIKKE_The_Goddess_Trio": "NIKKE Goddess Trio",
    "TorielRina": "Toriel Rina",
    "Yuzuha Blessed Makeup": "Yuzuha Blessed Makeup",
    "yuzuha_anka_outfit": "Yuzuha Anka Outfit",
}

LOADOUTS = {
    "Black tie": [
        "Chess Queen Burnice",
        "Puppeteer Maiden Rina",
        "Strike Team 6 Miyabi",
        "Starlight Knight Billy",
        "Alice Lolita",
        "Rippling Cerulean Hat",
        "Yuzuha Blessed Makeup",
    ],
    "Beach day": [
        "Sky Scroll Alice",
        "Sixth Streetwear Belle",
        "Blueberry Candy Burnice",
        "Sakura Miyabi",
        "Yuzuha Anka Outfit",
        "NIKKE Goddess Trio",
    ],
    "Main squad": [
        "Tired Cutie Makeup",
        "Chess Queen Burnice",
        "Sakura Miyabi",
        "Puppeteer Maiden Rina",
        "Starlight Knight Billy",
        "NIKKE Goddess Trio",
        "Alice Lolita",
    ],
}
ACTIVE = LOADOUTS["Main squad"]
FAVOURITES = ["Belle Cozy Pilot", "Sakura Miyabi"]


def build(home):
    """Makes [home] from nothing. What an earlier run left there is thrown away."""
    if missing := [folder for folder in MODS if not (DEV_LIBRARY / folder).is_dir()]:
        sys.exit(f"Not in {DEV_LIBRARY}: {', '.join(missing)}. Install them in the dev build, or change MODS in stage.py.")
    if home.exists():
        shutil.rmtree(home)
    library, zzmi, app = home / "Zenith/library", home / "Games/XXMI/ZZMI", home / "app"
    for folder in (library, zzmi / "Mods", app):
        folder.mkdir(parents=True)
    (zzmi / "d3dx.ini").write_text("[Loader]\n")

    entries = {}
    for index, (folder, name) in enumerate(sorted(MODS.items(), key=lambda mod: mod[1])):
        _copy_mod(DEV_LIBRARY / folder, library / name)
        entries[name] = _date_and_entry(library / name, name, index)
    for name in ACTIVE:
        (zzmi / "Mods" / name).symlink_to(library / name)

    loadouts = [
        {"id": name, "name": name, "saved_at": "2026-12-20T18:00:00.000Z", "entries": [entries[mod] for mod in mods]}
        for name, mods in LOADOUTS.items()
    ]
    _write(app / "loadouts.json", {"schema_version": 1, "loadouts": loadouts})
    _write(app / "config.json", {
        "mods_path": str(library),
        "zzmi_path": str(zzmi),
        "save_mods_path": str(zzmi / "Mods"),
        "active_mods": ACTIVE,
        "favorite_mods": FAVOURITES,
        "theme": "dark",
        "accent": "violet",
        "language": "en",
        "first_run": False,
        "hide_empty_characters": True,
        "content_filter": "hide",
        "file_logging": False,
        "app_update_check_on_launch": False,
        "sort_mode": "nameAsc",
    })


def _copy_mod(source, target):
    """Copies what the app reads. Every other file becomes an empty one of the same size, so the sizes shown are real."""
    for folder, _, files in os.walk(source):
        inside = Path(folder).relative_to(source)
        there = target / inside
        there.mkdir(parents=True, exist_ok=True)
        own_data = {".zenith", ".zzz-mod-manager"} & set(inside.parts)
        for file in files:
            if own_data or file.lower().endswith(".ini"):
                shutil.copy2(Path(folder) / file, there / file)
            else:
                with open(there / file, "wb") as empty:
                    empty.truncate((Path(folder) / file).stat().st_size)


def _date_and_entry(mod, name, index):
    """Spreads the install dates over two months, and returns the mod as a loadout stores it."""
    file = next(mod.glob(".z*/metadata.json"))
    metadata = json.loads(file.read_text())
    if metadata.get("origin", {}).get("installed_at"):
        month, day = 12 if index % 3 else 11, index * 7 % 27 + 1
        metadata["origin"]["installed_at"] = f"2026-{month}-{day:02d}T18:00:00.000000Z"
        _write(file, metadata)
    return {"uid": metadata["uid"], "name": name, "character_id": metadata.get("character_id")}


def _write(file, data):
    file.write_text(json.dumps(data, ensure_ascii=False, indent=1))
