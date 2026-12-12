import importlib.util
import pathlib
import unittest

spec = importlib.util.spec_from_file_location("dependency_check", pathlib.Path(__file__).with_name("check-dependencies.py"))
check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(check)


class AdvisoryRanges(unittest.TestCase):
    def test_numeric_versions_and_range_boundaries(self):
        self.assertFalse(check.affected("1.10.0", "< 1.3.0"))
        disjoint = "< 1.3.0 || >= 2.0.0, <= 2.1.0"
        self.assertTrue(check.affected("1.2.9", disjoint))
        self.assertFalse(check.affected("1.10.0", disjoint))
        self.assertTrue(check.affected("2.0.0", disjoint))
        self.assertTrue(check.affected("2.1.0", disjoint))
        self.assertFalse(check.affected("2.1.1", disjoint))
        self.assertFalse(check.affected("2.1.0", ">= 2.0.0, < 2.1.0"))
        interval = "2.0.0 - 2.1.0"
        self.assertTrue(check.affected("2.0.0", interval))
        self.assertTrue(check.affected("2.1.0", interval))
        self.assertFalse(check.affected("2.1.1", interval))

    def test_unknown_range_or_unreleased_pin_cannot_pass(self):
        for expression in ["^1.0.0", "*", "", "< unknown", ">= 1.0.0 < 2.0.0"]:
            with self.assertRaises(ValueError):
                check.affected("5.1.1", expression)
        with self.assertRaises(ValueError):
            check.affected("5.1.1-beta.1", "< 5.2.0")

    def test_only_exact_public_github_sources_are_requested(self):
        self.assertEqual(check.repository("https://github.com/apple/swift-crypto.git"), "apple/swift-crypto")
        for location in ["https://github.com.evil.test/a/b", "https://github.com/a/b?token=secret", "ssh://github.com/a/b"]:
            with self.assertRaises(ValueError):
                check.repository(location)

    def test_platform_graph_excludes_inactive_revision_pin(self):
        pins = [
            {"location": "https://github.com/apple/swift-crypto.git", "state": {"version": "5.1.1"}},
            {"location": "https://github.com/FluidInference/FluidAudio.git", "state": {"revision": "abc"}},
        ]
        graph = {"url": "/workspace", "dependencies": [
            {"url": pins[0]["location"], "dependencies": []}]}
        self.assertEqual(check.active_pins(pins, graph), [pins[0]])
        self.assertEqual(check.version(check.active_pins(pins, graph)[0]["state"]["version"]), (5, 1, 1))
        graph["dependencies"].append({"url": pins[1]["location"], "dependencies": []})
        self.assertEqual(check.active_pins(pins, graph), pins)
        with self.assertRaises(ValueError):
            check.version(check.active_pins(pins, graph)[1]["state"].get("version", ""))

    def test_unlocked_active_dependency_fails_closed(self):
        with self.assertRaises(ValueError):
            check.active_pins([], {"url": "https://github.com/apple/swift-crypto.git", "dependencies": []})

    def test_malformed_graph_cannot_silently_skip_advisories(self):
        for graph in [{}, {"url": "/workspace"}, {"url": "ssh://host/repo", "dependencies": []}]:
            with self.assertRaises(ValueError):
                check.active_pins([], graph)


if __name__ == "__main__":
    unittest.main()
