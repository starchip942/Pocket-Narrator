#!/usr/bin/env python3
"""Put function names into a crash report sent by the app (TTSCore/CrashReport.swift).

    python3 scripts/symbolicate.py report.txt path/to/symbols-folder

The folder holds the unpacked .dSYM bundles of the build that crashed: the "symbols" artifact of its TestFlight run.
Needs llvm-symbolizer and llvm-dwarfdump (apt install llvm).
"""
import pathlib
import re
import subprocess
import sys

report, folder = pathlib.Path(sys.argv[1]).read_text(), pathlib.Path(sys.argv[2])
symbols = {}
for file in folder.glob("**/Contents/Resources/DWARF/*"):
    found = subprocess.run(["llvm-dwarfdump", "--uuid", str(file)], capture_output=True, text=True, check=True).stdout
    symbols.update({uuid: str(file) for uuid in re.findall(r"UUID: (\S+)", found)})
uuids = dict(re.findall(r"^Binary: (.+) (\S+)$", report, re.M))

for line in report.splitlines():
    frame = re.match(r"^\d+ (.+) \+ (\d+)$", line)
    file = symbols.get(uuids.get(frame[1], "").upper()) if frame else None
    if file:
        name = subprocess.run(["llvm-symbolizer", "--relative-address", "--demangle", "--output-style=GNU", "-f", "-p",
                               f"--obj={file}", hex(int(frame[2]))], capture_output=True, text=True, check=True).stdout
        line += "  " + " <- ".join(name.split("\n")).strip(" <-")
    print(line)
