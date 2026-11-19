#!/usr/bin/env python3
"""Check test routing with fake tools; never compile or access the desktop."""
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
DESKTOP_IMPORTS = {"AppKit", "Cocoa", "MetalKit", "ApplicationServices", "Carbon", "ScreenCaptureKit"}
DESKTOP_API = re.compile(
    r"\bNSPasteboard\s*\.\s*general\b|"
    r"\b(?:NSApplication|NSApp|NSWindow|NSPanel|NSWorkspace|NSRunningApplication|NSEvent|NSCursor|NSScreen|CGEvent\w*|"
    r"AXUIElement\w*|AXIsProcessTrusted\w*|SCShareableContent|SCScreenshotManager|"
    r"CGWarpMouseCursorPosition|CGDisplayHideCursor|CGDisplayShowCursor|"
    r"CGAssociateMouseAndMouseCursorPosition|CGDisplayCreateImage\w*|CGWindowListCreateImage\w*|"
    r"CGWindowListCopyWindowInfo|CGDisplayStream\w*)\s*(?:[?!]\s*)?[.(]"
)


class HeadlessEntrypoints(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix="oneshot-headless-routing-")
        self.addCleanup(self.temporary.cleanup)
        self.directory = Path(self.temporary.name)
        self.log = self.directory / "calls.jsonl"
        for name in ("swift", "python3", "xcrun", "open", "osascript"):
            tool = self.directory / name
            tool.write_text(
                f"#!{sys.executable}\n"
                "import json, os, sys\n"
                "with open(os.environ['UI_TEST_CALL_LOG'], 'a') as log:\n"
                "    log.write(json.dumps([os.path.basename(sys.argv[0]), *sys.argv[1:]]) + '\\n')\n"
                "if os.path.basename(sys.argv[0]) in ('open', 'osascript'):\n"
                "    sys.exit('Desktop commands are forbidden in routing tests')\n"
            )
            tool.chmod(0o755)
        self.environment = dict(os.environ)
        self.environment.pop("ONESHOT_TEST_JOBS", None)
        self.environment.pop("ALLOW_DESKTOP", None)
        self.environment["PATH"] = str(self.directory) + os.pathsep + os.environ["PATH"]
        self.environment["UI_TEST_CALL_LOG"] = str(self.log)

    def run_command(self, *command, **environment):
        return subprocess.run(
            command, cwd=ROOT, env={**self.environment, **environment},
            text=True, capture_output=True, timeout=15,
        )

    def calls(self):
        return [json.loads(line) for line in self.log.read_text().splitlines()] if self.log.exists() else []

    def assert_headless(self, result, jobs="2"):
        self.assertEqual(result.returncode, 0, result.stderr)
        calls = self.calls()
        self.assertEqual([call[0] for call in calls], ["python3", "swift", "swift"])
        self.assertEqual(calls[0][1:], ["scripts/checks/test-ui-headless-entrypoints.py"])
        for call in calls[1:]:
            self.assertEqual(call[1], "test")
            self.assertIn("--no-parallel", call)
            self.assertEqual(call[call.index("--jobs") + 1], jobs)
            self.assertIn("-Xswiftc", call)
            self.assertEqual(call[call.index("-Xswiftc") + 1], "-j" + jobs)
            self.assertNotIn("--allow-desktop", call)
        self.assertIn("--package-path", calls[1])
        self.assertIn("CatalogHeadlessTests", calls[2][-1])
        self.assertIn("AsyncOptionsRendererTests", calls[2][-1])
        self.assertIn("EmojiPickerCatalogTests", calls[2][-1])
        self.assertIn("DatePortsGalleryTests", calls[2][-1])
        self.assertIn("GanttRendererTests", calls[2][-1])
        self.assertIn("DataFlowFixtureTests", calls[2][-1])
        self.assertIn("DiagramPortsGalleryTests", calls[2][-1])
        self.assertIn("RowGraphCatalogTests", calls[2][-1])
        for suite in ["AnchoredCommentsGalleryTests", "LivePresenceFixtureTests", "ChatInboxCatalogTests", "CollaborationPortsGalleryTests", "OnboardingTourGalleryTests", "CommandPaletteCatalogTests", "UILibraryAsyncAlertDialogTests", "OverlayPortsGalleryTests", "UILibraryPricingTableTests", "UILibraryCheckoutTests", "ProfileChecklistGalleryTests", "PagePortsGalleryTests", "PageToastsTests", "PageConfettiRegressionTests", "GeographyFixtureTests", "AgentRunGalleryTests", "MapRunPortsGalleryTests", "MapRunCompositeFocusTests", "AgentRunCaptionWrapTests", "KanbanGalleryTests", "SchedulerGalleryTests", "OrgChartGalleryTests", "LayerThemeResolutionTests", "LayoutPortsGalleryTests", "MediaImageIOTests", "MediaArtworkCacheTests", "MediaCardsGalleryTests", "AvatarUploadGalleryTests", "MasonryGalleryFixtureTests", "MediaPortsGalleryTests", "DataGridGalleryTests", "BinaryGalleryTests", "BinaryLargeFixtureMapBudgetTests", "DataPortsGalleryTests", "PageToastActionsTests"]:
            self.assertIn(suite, calls[2][-1])

    def test_default_wrapper(self):
        self.assert_headless(self.run_command("bash", "scripts/checks/check-ui-library.sh"))

    def test_dev_route(self):
        self.assert_headless(self.run_command("zsh", "scripts/dev.sh", "check", "ui-library"))

    def test_make_route(self):
        self.assert_headless(self.run_command("make", "test-ui-library"))

    def test_build_concurrency_override(self):
        self.assert_headless(self.run_command("bash", "scripts/checks/check-ui-library.sh", ONESHOT_TEST_JOBS="1"), jobs="1")

    def test_desktop_flag_cannot_switch_routine_checks(self):
        for command in (
            ("bash", "scripts/checks/check-ui-library.sh", "--allow-desktop"),
            ("zsh", "scripts/dev.sh", "check", "ui-library", "--allow-desktop"),
        ):
            with self.subTest(command=command):
                self.assertEqual(self.run_command(*command).returncode, 2)
                self.assertEqual(self.calls(), [])

    def test_inherited_desktop_opt_in_cannot_switch_routine_checks(self):
        self.assert_headless(self.run_command("bash", "scripts/checks/check-ui-library.sh", ALLOW_DESKTOP="1"))

    def test_bad_job_count_stops_before_tools(self):
        for jobs in ("0", "-1", "two"):
            with self.subTest(jobs=jobs):
                self.assertEqual(self.run_command("bash", "scripts/checks/check-ui-library.sh", ONESHOT_TEST_JOBS=jobs).returncode, 2)
                self.assertEqual(self.calls(), [])

    def test_bad_preview_job_count_stops_before_tools(self):
        for script in ("build-ui-library.sh", "build-ui-library-headless.sh"):
            for jobs in ("0", "-1", "two"):
                with self.subTest(script=script, jobs=jobs):
                    result = self.run_command("zsh", "scripts/previews/" + script, ONESHOT_BUILD_JOBS=jobs)
                    self.assertEqual(result.returncode, 2, result.stderr)
                    self.assertIn("positive integer", result.stderr)
                    self.assertEqual(self.calls(), [])

    def test_native_wrapper_refuses_before_cursor_access_or_child_launch(self):
        # Even if the wrapper's guard regresses, this test must never load
        # CoreGraphics, read the cursor, or start the native executable.
        runner = """
import ctypes, runpy, subprocess, sys
def forbidden(*args, **kwargs):
    raise AssertionError('Desktop API or child launch reached before refusal')
ctypes.CDLL = forbidden
subprocess.run = forbidden
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name='__main__')
"""
        result = self.run_command(sys.executable, "-c", runner, "scripts/checks/run-native-gallery-check.py", str(self.directory / "xcrun"), str(self.directory / "native.log"))
        self.assertEqual(result.returncode, 1)
        self.assertIn("explicit user request", result.stderr)
        self.assertEqual(self.calls(), [])
        self.assertFalse((self.directory / "native.log").exists())

    def test_native_make_target_requires_opt_in_before_compiling(self):
        result = self.run_command("make", "test-ui-native", "ALLOW_DESKTOP=")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("explicit user request", result.stderr)
        self.assertEqual(self.calls(), [])

    def test_desktop_routes_refuse_before_compiling(self):
        for task in ("glass", "backdrop-drag", "accessibility", "composer-surface", "text-size", "chat-content", "rich-markup"):
            with self.subTest(task=task):
                result = self.run_command("zsh", "scripts/dev.sh", "check", task, ALLOW_DESKTOP="1")
                self.assertEqual(result.returncode, 2, result.stderr)
                self.assertIn("explicit user request", result.stderr)
                self.assertEqual(self.calls(), [])
        # This standalone shell entrypoint bypasses dev.sh, so it must refuse
        # before SwiftPM/compiler calls as well, including inherited opt-in.
        result = self.run_command("zsh", "scripts/checks/check-rich-markup.sh", ALLOW_DESKTOP="1")
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("explicit user request", result.stderr)
        self.assertEqual(self.calls(), [])

    def test_native_swift_guards_precede_application_creation(self):
        # Inspect source only: never launch either native test executable, even
        # to test its refusal. The Python wrapper is tested separately above.
        for relative in (
            "scripts/checks/check-ui-library.swift",
            "scripts/checks/check-glass-controls.swift",
            "scripts/checks/check-backdrop-drag.swift",
            "scripts/checks/check-control-accessibility.swift",
            "scripts/checks/check-composer-surface.swift",
            "scripts/checks/check-text-size.swift",
            "scripts/checks/check-chat-content.swift",
            "scripts/checks/check-rich-markup.swift",
            "scripts/checks/check-pointer-scroll.swift",
            "scripts/checks/check-composer-paste.swift",
            "Packages/OneShotUI/Examples/EditingCheck/main.swift",
        ):
            with self.subTest(path=relative):
                source = (ROOT / relative).read_text()
                main = source.index("static func main(")
                guard = source.index('guard CommandLine.arguments.contains("--allow-desktop")', main)
                refusal = source.index("exit(2)", guard)
                application = source.index("NSApplication.shared", main)
                self.assertLess(guard, refusal)
                self.assertLess(refusal, application)
                if "NSPasteboard.general" in source[main:]:
                    self.assertLess(refusal, source.index("NSPasteboard.general", main))

    def test_offscreen_renderers_do_not_import_desktop_frameworks(self):
        # Keep the visual QA entrypoint separate from AppKit/MetalKit previews.
        # Metal itself renders private textures without a window or OS input.
        sources = sorted((ROOT / "impl/swift/Examples/OneShotUICatalogHeadless").glob("*.swift"))
        self.assertTrue(sources)
        for path in sources:
            with self.subTest(path=path.name):
                self.assert_no_desktop_code(path)

    def assert_no_desktop_code(self, path, *, check_imports=True):
        source = path.read_text()
        # Include qualified and attributed imports, not just `import AppKit`.
        imports = set(re.findall(r"\bimport\s+(?:(?:class|struct|enum|func|var|let|typealias|protocol)\s+)?(\w+)", source))
        if check_imports:
            self.assertFalse(imports & DESKTOP_IMPORTS, str(path))
        self.assertNotRegex(source, DESKTOP_API, str(path))

    def test_headless_dependency_sources_keep_desktop_code_out(self):
        # Check transitive drawing dependencies too: inspecting only the CLI
        # would miss window/cursor code introduced into a shared helper.
        for directory in (
            "Packages/OneShotUI/Sources/OneShotUI",
            "Packages/OneShotUI/Tests",
            "impl/swift/Sources/StingProtocol",
            "impl/swift/Sources/StingRender",
            "impl/swift/Examples/OneShotUICatalogSupport",
            "impl/swift/Examples/OneShotUICatalogTests",
            # Swift discovers the entire test bundle before applying --filter.
            # Include other suites so a matching name or initializer cannot
            # introduce desktop code outside the explicit catalog allowlist.
            "impl/swift/Tests/StingTests",
        ):
            sources = sorted((ROOT / directory).rglob("*.swift"))
            self.assertTrue(sources, directory)
            for path in sources:
                with self.subTest(path=str(path.relative_to(ROOT))):
                    self.assert_no_desktop_code(path)

        # The optional GPU backend also serves MTKView and uses NSImage for
        # glyphs. Those imports are legitimate; desktop creation, capture and
        # input APIs are still forbidden inside its shared rendering code.
        for path in (ROOT / "Packages/OneShotUI/Sources/OneShotUIMetal").rglob("*.swift"):
            with self.subTest(path=str(path.relative_to(ROOT))):
                self.assert_no_desktop_code(path, check_imports=False)

    def test_every_selected_catalog_suite_has_a_headless_source(self):
        script = (ROOT / "scripts/checks/check-ui-library-headless.sh").read_text()
        match = re.search(r"--filter '([^']+)'", script)
        self.assertIsNotNone(match)
        sources = {
            path: path.read_text()
            for path in (ROOT / "impl/swift").rglob("*Tests/*.swift")
        }
        for suite in match[1].split("|"):
            with self.subTest(suite=suite):
                self.assertRegex(suite, r"^[A-Za-z][A-Za-z0-9]*$")
                declarations = [
                    path for path, source in sources.items()
                    if re.search(r"\b(?:struct|class|enum)\s+" + re.escape(suite) + r"\b", source)
                ]
                self.assertEqual(len(declarations), 1, f"Missing or ambiguous suite: {suite}")
                self.assert_no_desktop_code(declarations[0])

    def test_production_sources_do_not_depend_on_the_catalog(self):
        for target in ("StingRender", "StingAppKit", "StingDesktop"):
            for path in (ROOT / "impl/swift/Sources" / target).glob("*.swift"):
                with self.subTest(path=path.name):
                    self.assertNotRegex(path.read_text(), r"\b(?:UILibrary\w*|OneShotUICatalog\w*)\b")
        manifest = (ROOT / "Package.swift").read_text()
        for target in ("StingRender", "StingAppKit", "StingDesktop"):
            declaration = re.search(
                r'\.(?:target|executableTarget)\(\s*name: "' + target + r'",(.*?)path:',
                manifest, re.S,
            ).group(1)
            self.assertNotIn("OneShotUICatalog", declaration)

    def test_shared_editors_are_independent_of_sting(self):
        for name in ("NativeTextInput", "NativeTextArea"):
            path = ROOT / "Packages/OneShotUI/Sources/OneShotUIAppKit" / (name + ".swift")
            source = path.read_text()
            self.assertIn("in host: NSView", source)
            self.assertNotRegex(source, r"\b(?:Sting\w*|UILibrary\w*|SurfaceCanvas)\b")

    def test_desktop_api_detector_catches_capture_and_input(self):
        # This never executes Swift or loads a desktop framework.
        for source in (
            "NSApplication.shared", "NSWindow(contentRect: r)",
            "NSEvent.mouseLocation", "CGEvent(source: nil)",
            "CGWarpMouseCursorPosition(point)", "CGDisplayCreateImage(display)",
            "CGWindowListCreateImage(rect, .optionAll, 0, [])",
            "NSApp.activate(ignoringOtherApps: true)", "NSApp?.activate()",
            "NSRunningApplication.current.activate(options: [])",
            "NSPanel(contentRect: rect)", "NSPasteboard.general",
            "NSCursor.current", "NSCursor.hide()", "NSScreen.main",
            "NSScreen.screens", "CGWindowListCopyWindowInfo(.optionAll, 0)",
            "CGDisplayStreamCreate(display, width, height, format, props, handler)",
            "AXUIElementCreateSystemWide()", "AXIsProcessTrusted()",
            "SCShareableContent.current", "SCScreenshotManager.captureImage()",
            "CGDisplayHideCursor(0)", "CGDisplayShowCursor(0)",
            "CGAssociateMouseAndMouseCursorPosition(false)",
        ):
            with self.subTest(source=source):
                self.assertRegex(source, DESKTOP_API)


if __name__ == "__main__":
    unittest.main()
