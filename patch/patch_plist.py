#!/usr/bin/env python3
"""Rename the sideloaded app to Windows and enable document import."""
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

    data["CFBundleIdentifier"] = "com.windows.arm"
    data["CFBundleName"] = "Windows"
    data["CFBundleDisplayName"] = "Windows"
    data["CFBundleIconFile"] = "WindowsIcon.png"
    data["CFBundleIconFiles"] = ["WindowsIcon.png"]
    data["UIFileSharingEnabled"] = True
    data["LSSupportsOpeningDocumentsInPlace"] = True
    data["CFBundleDocumentTypes"] = [{
        "CFBundleTypeName": "Windows disk image",
        "CFBundleTypeRole": "Viewer",
        "LSItemContentTypes": ["public.iso-image", "public.disk-image", "public.data"],
        "CFBundleTypeExtensions": ["iso", "img", "qcow2"],
    }]

    modes = data.get("UIBackgroundModes", [])
    if "audio" not in modes:
        modes.append("audio")
    data["UIBackgroundModes"] = modes

    with path.open("wb") as f:
        plistlib.dump(data, f)
    print(f"patched {path}: Windows / com.windows.arm")


if __name__ == "__main__":
    main()
