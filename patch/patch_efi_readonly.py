#!/usr/bin/env python3
"""Make the EFI variables pflash read-only so QEMU state snapshots work."""
import pathlib
import sys

p = pathlib.Path(sys.argv[1])
s = p.read_text(encoding="utf-8")
old = '''                "file.filename="
                vars
                if !isUseFileLock {'''
new = '''                "file.filename="
                vars
                // A writable pflash backend blocks QEMU savevm/loadvm.
                "readonly=on"
                if !isUseFileLock {'''
if old not in s:
    sys.exit("FATAL: efi vars anchor not found")
p.write_text(s.replace(old, new, 1), encoding="utf-8")
print("patched EFI vars pflash -> readonly=on")
