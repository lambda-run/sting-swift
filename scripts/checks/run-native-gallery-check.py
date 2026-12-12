#!/usr/bin/env python3
"""Explicit desktop-only check; restore the OS cursor even if the child traps."""
import ctypes
import pathlib
import subprocess
import sys


class Point(ctypes.Structure):
    _fields_ = [("x", ctypes.c_double), ("y", ctypes.c_double)]


def main():
    if len(sys.argv) < 3:
        raise SystemExit("usage: run-native-gallery-check.py EXECUTABLE LOG --allow-desktop [CHECK_ARGUMENTS...]")
    # Refuse before loading CoreGraphics or reading/moving the user's cursor.
    # Keep the explicit flag in the child arguments so its own guard also checks it.
    if "--allow-desktop" not in sys.argv[3:]:
        raise SystemExit(
            "Desktop gallery checks require an explicit user request and --allow-desktop. "
            "Use scripts/checks/check-ui-library.sh for headless validation."
        )
    graphics = ctypes.CDLL("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics")
    foundation = ctypes.CDLL("/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation")
    graphics.CGEventCreate.argtypes = [ctypes.c_void_p]
    graphics.CGEventCreate.restype = ctypes.c_void_p
    graphics.CGEventGetLocation.argtypes = [ctypes.c_void_p]
    graphics.CGEventGetLocation.restype = Point
    graphics.CGWarpMouseCursorPosition.argtypes = [Point]
    graphics.CGWarpMouseCursorPosition.restype = ctypes.c_int32
    foundation.CFRelease.argtypes = [ctypes.c_void_p]
    foundation.CFRelease.restype = None
    event = graphics.CGEventCreate(None)
    if not event:
        raise SystemExit("Cannot capture the cursor before the native check")
    original = graphics.CGEventGetLocation(event)
    foundation.CFRelease(event)
    log = pathlib.Path(sys.argv[2])
    log.parent.mkdir(parents=True, exist_ok=True)
    restored = 0
    try:
        with log.open("wb") as output:
            result = subprocess.run([sys.argv[1], *sys.argv[3:]], stdout=output, stderr=subprocess.STDOUT)
    finally:
        restored = graphics.CGWarpMouseCursorPosition(original)
    if restored:
        raise SystemExit(f"Cursor restoration failed with CoreGraphics status {restored}")
    raise SystemExit(result.returncode if result.returncode >= 0 else 128 - result.returncode)


if __name__ == "__main__":
    main()
