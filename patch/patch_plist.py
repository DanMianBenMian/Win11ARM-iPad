#!/usr/bin/env python3
"""Idempotently add the file-sharing and audio keys to UTM's iOS Info.plist."""
import argparse
import pathlib
import plistlib


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--plist", required=True)
    args = parser.parse_args()
    path = pathlib.Path(args.plist)
    with path.open("rb") as f:
        data = plistlib.load(f)
    data["CFBundleDisplayName"] = "Win11ARM"
    data["UIFileSharingEnabled"] = True
    data["LSSupportsOpeningDocumentsInPlace"] = True
    modes = data.get("UIBackgroundModes", [])
    if "audio" not in modes:
        modes.append("audio")
    data["UIBackgroundModes"] = modes
    with path.open("wb") as f:
        plistlib.dump(data, f)
    print(f"patched {path}")


if __name__ == "__main__":
    main()
