#!/usr/bin/env python3
"""Package an unsigned, physical-device .app for a sideload signing tool."""
import pathlib
import plistlib
import zipfile

root = pathlib.Path(__file__).resolve().parent.parent
app = root / "build/device/Build/Products/Release-iphoneos/TDLPocket.app"
info = plistlib.loads((app / "Info.plist").read_bytes())
assert info["CFBundleSupportedPlatforms"] == ["iPhoneOS"], "Must package the device build"
assert info["CFBundleShortVersionString"] == "0.1.1", "Wrong app version"
assert (app / info["CFBundleExecutable"]).is_file(), "Executable is missing"
output = root / "dist/TDLPocket-0.1.1-unsigned.ipa"
output.parent.mkdir(exist_ok=True)
with zipfile.ZipFile(output, "w", zipfile.ZIP_DEFLATED) as archive:
    for path in sorted(app.rglob("*")):
        if path.is_file():
            archive.write(path, pathlib.Path("Payload") / app.name / path.relative_to(app))
with zipfile.ZipFile(output) as archive:
    assert archive.testzip() is None, "Corrupt IPA archive"
    assert "Payload/TDLPocket.app/TDLPocket" in archive.namelist()
print(f"{output.name}: {output.stat().st_size / 1024 / 1024:.1f} MiB")

project = root / "dist/TDLPocket-0.1.1-project.zip"
included = ["App", "native", "scripts", "Frameworks", "TDLPocket.xcodeproj",
            "project.yml", "README.md", "LICENSE", ".gitignore", "VALIDATION.md"]
with zipfile.ZipFile(project, "w", zipfile.ZIP_DEFLATED) as archive:
    for relative in included:
        entry = root / relative
        if not entry.exists():
            continue
        paths = entry.rglob("*") if entry.is_dir() else [entry]
        for path in sorted(paths):
            if path.is_file() and path.name != ".DS_Store" and "xcuserdata" not in path.parts:
                archive.write(path, pathlib.Path("TDLPocket") / path.relative_to(root))
with zipfile.ZipFile(project) as archive:
    assert archive.testzip() is None, "Corrupt project archive"
print(f"{project.name}: {project.stat().st_size / 1024 / 1024:.1f} MiB")
