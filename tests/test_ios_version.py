"""Sovelluksen versio on muotoa major.minor.patch ja kirjattu muutoslokiin."""

import re
from pathlib import Path

IOS = Path(__file__).parents[1] / "ios"


def test_version_is_semver_and_logged():
    text = (IOS / "Vaalikone/Versio.xcconfig").read_text(encoding="utf-8")
    config = dict(re.findall(r"^(\w+) = (\S+)$", text, re.M))
    version = config["MARKETING_VERSION"]
    assert re.fullmatch(r"\d+\.\d+\.\d+", version)
    latest = re.search(r"^## (.+?),", (IOS / "CHANGELOG.md").read_text(encoding="utf-8"), re.M)[1]
    assert latest == f"{version} ({config['CURRENT_PROJECT_VERSION']})"
