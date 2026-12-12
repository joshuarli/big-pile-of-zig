"""Tests for the dependency hold rule in update-deps.py."""

import importlib.util
import unittest
from pathlib import Path

_SPEC = importlib.util.spec_from_file_location(
    "update_deps", Path(__file__).with_name("update-deps.py")
)
assert _SPEC is not None and _SPEC.loader is not None
update_deps = importlib.util.module_from_spec(_SPEC)
_SPEC.loader.exec_module(update_deps)

COMMIT_PIN_046 = """
        .tls = .{
            .url = "git+https://github.com/baskingspot/tls#83f5630114cf624f12d26d3877720c7e4e02dda9",
            .hash = "tls-0.4.6-nf2MKCXDQgCZlpIX2Mi6h1kpohCSmRnFwO3FOScQ2C-T",
        },
"""

TAG_PIN_046 = """
        .tls = .{
            .url = "https://baskingspot.dev/tls/v0.4.6.tar.gz",
            .hash = "tls-0.4.6-nf2MKL2lQgC8YdPb9L-G2pzigRSo1YRrOXzJ8Rjw3vKR",
        },
"""

MIXED = """
        .stdx = .{
            .url = "https://baskingspot.dev/stdx/v0.7.0.tar.gz",
            .hash = "stdx-0.7.0-CcWegjd2EwBXWoLyHcyJ4DDyeDccHhV4B6IDieleNaUw",
        },
        .tls = .{
            .url = "git+https://github.com/baskingspot/tls#83f5630114cf624f12d26d3877720c7e4e02dda9",
            .hash = "tls-0.4.6-nf2MKCXDQgCZlpIX2Mi6h1kpohCSmRnFwO3FOScQ2C-T",
        },
"""


class PinnedVersion(unittest.TestCase):
    def test_reads_each_dependency_s_own_label(self):
        self.assertEqual("0.7.0", update_deps.pinned_version(MIXED, "stdx"))
        self.assertEqual("0.4.6", update_deps.pinned_version(MIXED, "tls"))

    def test_missing_label_is_none(self):
        self.assertIsNone(update_deps.pinned_version(TAG_PIN_046, "stdx"))


class HoldsCommitPin(unittest.TestCase):
    def test_commit_pin_survives_a_tag_of_the_same_version(self):
        self.assertTrue(update_deps.holds_commit_pin(COMMIT_PIN_046, "tls", "v0.4.6"))

    def test_commit_pin_moves_to_a_newer_tag(self):
        self.assertFalse(update_deps.holds_commit_pin(COMMIT_PIN_046, "tls", "v0.6.1"))

    def test_a_tag_pin_is_not_a_commit_pin(self):
        self.assertFalse(update_deps.holds_commit_pin(TAG_PIN_046, "tls", "v0.4.6"))

    def test_an_unlabelled_hash_does_not_hold(self):
        unlabelled = TAG_PIN_046.replace('"tls-0.4.6-', '"tls-x-')
        self.assertFalse(update_deps.holds_commit_pin(unlabelled, "tls", "v0.4.6"))


if __name__ == "__main__":
    unittest.main()
