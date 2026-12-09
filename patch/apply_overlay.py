#!/usr/bin/env python3
"""Inject the Win11ARM-iPad kiosk overlay into a UTM source checkout.

Anchors are asserted so a UTM upstream change fails the build loudly instead
of silently producing a stock UTM IPA.
"""
import argparse
import pathlib
import sys

ROOT_ANCHOR = "UTMSingleWindowView(data: data)"
FLOAT_ANCHOR = ".modifier(VMToolbarOrnamentModifier(state: $state))"


def read(path):
    return path.read_text(encoding="utf-8")


def write(path, text):
    path.write_text(text, encoding="utf-8", newline="\n")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--utm", required=True, help="path to UTM source checkout")
    parser.add_argument("--overlay", required=True, help="path to overlay directory")
    args = parser.parse_args()

    utm = pathlib.Path(args.utm)
    overlay = pathlib.Path(args.overlay)

    app = utm / "Platform" / "iOS" / "UTMApp.swift"
    window = utm / "Platform" / "iOS" / "VMWindowView.swift"

    app_text = read(app)
    window_text = read(window)

    if ROOT_ANCHOR not in app_text:
        sys.exit(f"FATAL: anchor {ROOT_ANCHOR!r} missing from {app}")
    if FLOAT_ANCHOR not in window_text:
        sys.exit(f"FATAL: anchor {FLOAT_ANCHOR!r} missing from {window}")

    # Xcode 27's iOS 27 SDK links a newer AppIntents symbol that iPadOS 27
    # beta 2 (24A5370h) does not export, causing dyld SIGABRT at launch.
    # UTM only uses AppIntents for shortcut dependency injection; drop it.
    app_text = app_text.replace("import AppIntents\n", "", 1)
    app_text = app_text.replace(
        """        if #available(iOS 16, *) {
            AppDependencyManager.shared.add(dependency: data)
        }
""",
        "",
        1,
    )

    app_text = app_text.replace(
        ROOT_ANCHOR,
        "Win11RootView(data: data).environmentObject(data)",
        1,
    )
    window_text = window_text.replace(
        FLOAT_ANCHOR,
        FLOAT_ANCHOR + "\n        .modifier(Win11FloatingKeyboardModifier(state: $state))",
        1,
    )

    core = "\n".join(
        read(overlay / name)
        for name in (
            "Win11Core.swift",
            "Win11VMBuilder.swift",
            "Win11ConfigView.swift",
        )
    )
    floating = read(overlay / "Win11FloatingKeyboard.swift")

    write(app, app_text + "\n\n// === Win11ARM-iPad kiosk overlay ===\n" + core + "\n")
    write(window, window_text + "\n\n// === Win11ARM-iPad kiosk overlay ===\n" + floating + "\n")

    print("overlay applied: UTMApp.swift, VMWindowView.swift")


if __name__ == "__main__":
    main()
