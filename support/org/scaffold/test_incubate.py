"""Tests for incubate.py: the names it accepts and the text it writes."""

import hashlib
import tempfile
import unittest
from pathlib import Path

import incubate as inc

SHA = "a" * 40


class NameTest(unittest.TestCase):
    def test_a_good_name_and_matching_directory_pass(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            inc.check_name("my-lib", Path(tmp) / "my-lib")

    def test_a_bad_name_is_refused(self) -> None:
        for bad in ("My-Lib", "1lib", "my lib", "-lib", ""):
            with self.assertRaises(SystemExit, msg=bad):
                inc.check_name(bad, Path("/tmp") / (bad or "x"))

    def test_the_directory_must_be_named_for_the_project(self) -> None:
        with self.assertRaises(SystemExit) as caught:
            inc.check_name("mylib", Path("/tmp/other"))
        self.assertIn("zig init", str(caught.exception))

    def test_a_directory_with_files_is_refused_and_an_empty_one_is_not(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            target = Path(tmp) / "mylib"
            target.mkdir()
            inc.check_name("mylib", target)
            (target / "x").write_text("x")
            with self.assertRaises(SystemExit):
                inc.check_name("mylib", target)


class TextTest(unittest.TestCase):
    def test_the_license_names_the_contributors_not_a_person(self) -> None:
        text = inc.render_license(2026)
        self.assertIn("Copyright (c) 2026 baskingspot contributors", text)
        self.assertTrue(text.startswith("MIT License"))
        self.assertNotIn("Robenolt", text)

    def test_the_readme_says_it_is_unstable(self) -> None:
        text = inc.render_readme("mylib", "Does a thing.")
        self.assertTrue(text.startswith("# mylib\n\nDoes a thing."))
        self.assertIn("incubating", text)

    def test_the_justfile_follows_the_house_style(self) -> None:
        text = inc.render_justfile("mylib", "Does a thing.")
        self.assertIn("[private]\ndefault:", text)
        self.assertIn("ci: test lint", text)
        for recipe in ("test", "lint", "fmt", "ci"):
            self.assertRegex(
                text, rf'\[doc\("[^"]+"\)\]\n\[group\("[a-z]+"\)\]\n{recipe}'
            )

    def test_the_ziglint_config_keeps_the_house_line_length(self) -> None:
        # A path that does not exist is a ziglint error, so the list holds only
        # what `zig init` writes.
        self.assertEqual(
            inc.ZIGLINT,
            ".{\n"
            '    .paths = .{ "build.zig", "src" },\n'
            "    .rules = .{\n"
            "        .Z024 = .{ .max_length = 100 },\n"
            "    },\n"
            "}\n",
        )

    def test_the_workflows_pin_the_gh_actions_release_by_sha_with_its_tag(self) -> None:
        for text in (inc.render_ci(SHA, "v1.2.3"), inc.render_zizmor(SHA, "v1.2.3")):
            self.assertIn(f"@{SHA} # v1.2.3", text)
            self.assertIn("permissions: {}", text)
        self.assertIn("secrets.CACHIX_AUTH_TOKEN", inc.render_ci(SHA, "v1.2.3"))
        self.assertNotIn("ubuntu-latest", inc.render_ci(SHA, "v1.2.3"))

    def test_agents_md_names_the_repo_and_the_settings_rule(self) -> None:
        text = inc.render_agents("mylib", "Does a thing.")
        self.assertIn("baskingspot/mylib", text)
        self.assertIn("just settings", text)


class UnchangedTest(unittest.TestCase):
    """The rendered text is the bytes every single-version repo was created
    from.

    These are the bytes every single-version repo was created from. A
    deliberate change to the single-version template updates a hash here in
    the same commit, so the change is visible in the diff rather than assumed.
    """

    def test_the_single_version_justfile_is_byte_identical(self) -> None:
        text = inc.render_justfile("mylib", "Does a thing.")
        self.assertEqual(
            hashlib.sha256(text.encode()).hexdigest(),
            "b724a1dfb92744b8938600787f8464a64f4e2f7a9cb2c347633efcf973a25a84",
        )
        self.assertNotIn("check: test", text)
        self.assertIn("\n    ziglint\n", text)

    def test_the_single_version_agents_md_is_byte_identical(self) -> None:
        text = inc.render_agents("mylib", "Does a thing.")
        self.assertEqual(
            hashlib.sha256(text.encode()).hexdigest(),
            "bf96c7cdd62804070a8f13f6c3b3d8cee965d1419de3f47ee85ba2b24deeefc9",
        )


class TemplateTest(unittest.TestCase):
    def test_the_template_is_the_single_version_library(self) -> None:
        self.assertEqual(inc.template_ref(None), "github:baskingspot/nix#zig-library")
        self.assertEqual(
            inc.template_ref("/tmp/nix#zig-library"),
            "/tmp/nix#zig-library",
        )


class ZigInitTest(unittest.TestCase):
    """The fix-ups for the tree `zig init` writes."""

    ROOT_ZIG = 'try writer.print("Run `zig build test` to run the tests.\\n", .{});\n'
    MAIN_ZIG = (
        "    // Try command `zig build test --fuzz -Doptimize=ReleaseFast` to see if "
        "it manages to fail this test case!\n"
    )

    def make_tree(self, root: Path) -> None:
        (root / "src").mkdir(parents=True)
        (root / "src" / "root.zig").write_text(self.ROOT_ZIG)
        (root / "src" / "main.zig").write_text(self.MAIN_ZIG)
        (root / "build.zig").write_text("pub fn build(b: *std.Build) void {}\n")

    def test_the_print_without_placeholders_becomes_a_write_all(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.make_tree(root)
            inc.patch_zig_init(root)
            text = (root / "src" / "root.zig").read_text()
            self.assertIn("writer.writeAll(", text)
            self.assertNotIn("writer.print(", text)

    def test_the_long_comment_is_wrapped_to_the_house_limit(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.make_tree(root)
            inc.patch_zig_init(root)
            lines = (root / "src" / "main.zig").read_text().splitlines()
            self.assertEqual(len(lines), 2)
            self.assertLessEqual(max(len(line.encode()) for line in lines), 100)

    def test_the_build_zig_is_left_alone(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            self.make_tree(root)
            before = (root / "build.zig").read_text()
            inc.patch_zig_init(root)
            self.assertEqual((root / "build.zig").read_text(), before)

    def test_a_tree_zig_did_not_write_is_refused(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "src").mkdir()
            (root / "src" / "root.zig").write_text("// nothing to patch\n")
            (root / "build.zig").write_text("pub fn build() void {}\n")
            with self.assertRaises(SystemExit):
                inc.patch_zig_init(root)


if __name__ == "__main__":
    unittest.main()
