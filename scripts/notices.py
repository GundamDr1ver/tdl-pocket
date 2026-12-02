#!/usr/bin/env python3
"""Bundle the licenses of the modules actually linked into the mobile core."""
import json
import pathlib
import subprocess

root = pathlib.Path(__file__).resolve().parent.parent
raw = subprocess.check_output(["go", "list", "-deps", "-json", "./mobile"], cwd=root / "native", text=True)
decoder = json.JSONDecoder()
modules = {}
while raw.strip():
    item, end = decoder.raw_decode(raw.lstrip())
    raw = raw.lstrip()[end:]
    module = item.get("Module", {})
    if module and not module.get("Main"):
        modules[module["Path"]] = module

notices = ["TDL Pocket 0.1.1\n\nInspired by iyear/tdl (AGPL-3.0), revision 70c561c0a6d44d8d7fffdea14988fc4104bc56d2.\nhttps://github.com/iyear/tdl\nNo tdl code is bundled or linked. Uses gotd/td directly.\n"]
go_root = pathlib.Path(subprocess.check_output(["go", "env", "GOROOT"], text=True).strip())
go_license = go_root / "LICENSE"
if not go_license.exists():
    go_license = go_root.parent / "LICENSE"  # Homebrew keeps the license beside libexec.
notices.append("\nGo runtime and standard library\n" + go_license.read_text())
mobile = json.loads(subprocess.check_output(["go", "list", "-m", "-json", "golang.org/x/mobile"], cwd=root / "native", text=True))
modules[mobile["Path"]] = mobile
for name, module in sorted(modules.items()):
    if not module.get("Dir"):
        module = json.loads(subprocess.check_output(
            ["go", "mod", "download", "-json", f"{name}@{module['Version']}"],
            cwd=root / "native", text=True,
        ))
    directory = pathlib.Path(module["Dir"])
    licenses = [p for p in directory.iterdir() if p.is_file() and p.name.lower().startswith(("license", "copying", "notice"))]
    if not licenses:
        raise RuntimeError(f"Missing license for {name}")
    notices.append(f"\n{'=' * 72}\n{name} {module['Version']}\n")
    for path in sorted(licenses):
        notices.append(f"\n{path.name}\n{path.read_text(errors='replace')}\n")
(root / "App" / "ThirdPartyNotices.txt").write_text("".join(notices))
print(f"Bundled licenses for {len(modules)} Go modules")
