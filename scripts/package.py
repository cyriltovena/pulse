#!/usr/bin/env python3
"""Package only the signed app and its notices, then smoke-test the archive."""

import gzip
import hashlib
import plistlib
from pathlib import Path
import re
import subprocess
import tarfile
import tempfile


APP = Path("build/Pulse.app")
DIST = Path("dist")
NOTICES = ("LICENSE", "THIRD-PARTY-NOTICES.md", "UNICODE-LICENSE.txt")
EXECUTABLE = "Contents/MacOS/Pulse"


def verify(app, version):
    executable = app / EXECUTABLE
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    if subprocess.check_output(["lipo", "-archs", executable], text=True).strip() != "arm64":
        raise SystemExit("Pulse requires a native arm64 build")
    if subprocess.check_output([executable, "--version"], text=True).strip() != f"Pulse {version}":
        raise SystemExit("Unexpected executable version")


def contents():
    files = [
        "Contents/Info.plist", EXECUTABLE, "Contents/_CodeSignature/CodeResources",
        "Contents/Resources/Pulse.icns", "Contents/Resources/Pulse-heart.png",
        "Contents/Resources/Pulse-liquid.png", "Contents/Resources/Licenses/LICENSE",
    ]
    files.extend(f"Contents/Resources/Licenses/blood/{name}" for name in NOTICES)
    actual = {str(f.relative_to(APP)) for f in APP.rglob("*") if f.is_file() or f.is_symlink()}
    if set(files) != actual:
        raise SystemExit(f"Unexpected bundle contents: {set(files) ^ actual}")
    for name in files:
        yield APP / name, f"Pulse.app/{name}"
    yield Path("LICENSE"), "LICENSE"
    for name in NOTICES:
        path = Path("third-party/blood") / name
        yield path, str(path)


def package():
    info = plistlib.loads((APP / "Contents/Info.plist").read_bytes())
    version = info["CFBundleShortVersionString"]
    if info["CFBundleIdentifier"] != "dev.cyriltovena.pulse" or not re.fullmatch(r"\d+\.\d+\.\d+", version):
        raise SystemExit("Invalid Pulse bundle identity or version")
    verify(APP, version)
    DIST.mkdir(exist_ok=True)
    folder = f"pulse-{version}-macos-arm64"
    with tempfile.TemporaryDirectory(dir=DIST) as temp:
        archive = Path(temp) / f"{folder}.tar.gz"
        # Construct fresh tar headers to omit usernames, extended attributes,
        # build paths and modification times from the distribution.
        with archive.open("wb") as file, gzip.GzipFile(filename="", fileobj=file, mode="wb", mtime=0) as gz:
            with tarfile.open(fileobj=gz, mode="w", format=tarfile.USTAR_FORMAT) as tar:
                for source, name in contents():
                    if source.is_symlink() or not source.is_file():
                        raise SystemExit(f"Expected a regular file: {source}")
                    item = tarfile.TarInfo(f"{folder}/{name}")
                    item.mode = 0o755 if name == f"Pulse.app/{EXECUTABLE}" else 0o644
                    item.size = source.stat().st_size
                    with source.open("rb") as stream:
                        tar.addfile(item, stream)
        subprocess.run(["tar", "-xzf", archive, "-C", temp], check=True)
        extracted = Path(temp) / folder / "Pulse.app"
        verify(extracted, version)
        subprocess.run([extracted / EXECUTABLE, "--sample"], check=True)
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        destination = DIST / archive.name
        archive.replace(destination)
        checksum = f"{archive.name}.sha256"
        (DIST / checksum).write_text(f"{digest}  {archive.name}\n")
        subprocess.run(["shasum", "-a", "256", "-c", checksum], cwd=DIST, check=True)
        print(f"{digest}  {destination}")


if __name__ == "__main__":
    package()
