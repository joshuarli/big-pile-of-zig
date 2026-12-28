#!/usr/bin/env python3
"""Negative controls for qualification result admission (no crypto execution)."""

import contextlib
import io
import tempfile
import unittest
from pathlib import Path

import compare


class ComparisonTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)

    def write(self, name, raw):
        path = self.root / name
        path.write_bytes(raw)
        return path

    def differential(self, left, right):
        inputs = self.write("input", b"op one\nop two\nop three\nop four\n")
        native = self.write("native", left)
        oracle = self.write("oracle", right)
        output = io.StringIO()
        with contextlib.redirect_stdout(output), contextlib.redirect_stderr(io.StringIO()):
            compare.differential(native, oracle, inputs)
        return output.getvalue()

    def test_differential_exact_values(self):
        identical = b"1 accept\n2 reject\n3 -\n4 00ff\n"
        self.assertEqual(
            self.differential(identical, identical),
            "qualification: differential results agree=4 disagree=0 total=4\n",
        )

    def test_differential_rejects_changed_values_even_when_ids_agree(self):
        base = b"1 accept\n2 reject\n3 -\n4 00ff\n"
        for different in [
            b"1 reject\n2 reject\n3 -\n4 00ff\n",
            b"1 accept\n2 reject\n3 00\n4 00ff\n",
            b"1 accept\n2 reject\n3 -\n4 00fe\n",
        ]:
            with self.subTest(different=different), self.assertRaises(SystemExit):
                self.differential(base, different)

    def test_differential_rejects_identically_malformed_or_incomplete_outputs(self):
        for malformed in [
            b"1 accept\n2 reject\n3 -\n",
            b"1 accept\n1 reject\n3 -\n4 00ff\n",
            b"2 accept\n1 reject\n3 -\n4 00ff\n",
            b"1 accept\n2 reject\n3 -\n5 00ff\n",
            b"1 accept\n2 reject\n3 -\n4\n",
            b"1 accept\n2 reject\n3 -\n4 00ff extra\n",
            b"1 accept\n2 reject\n3 -\n4 00FF\n",
            b"1 accept\n2 reject\n3 -\n4 f\n",
            b"1 accept\n2 reject\n3 -\n4 00ff",
            b"1 accept\n2 reject\n3 -\n4  00ff\n",
            b"1 accept\n2 reject\n3 -\n4\t00ff\n",
            b"",
        ]:
            with self.subTest(malformed=malformed), self.assertRaises(SystemExit):
                self.differential(malformed, malformed)

    def vectors(self, data):
        inputs = self.write("input", b"# provenance\nfixture\nskip acceptable\nfixture\n")
        native = self.write("native", data)
        output = io.StringIO()
        with contextlib.redirect_stdout(output), contextlib.redirect_stderr(io.StringIO()):
            compare.summary("vectors", native, inputs)
        return output.getvalue()

    def test_vectors_preserve_skip_dispositions(self):
        self.assertEqual(
            self.vectors(b"1 pass\n2 skip acceptable\n3 pass\n"),
            "qualification: vectors results pass=2 fail=0 skip=1\n",
        )

    def test_vectors_reject_failure_and_incomplete_or_reclassified_rows(self):
        for malformed in [
            b"1 pass\n2 skip acceptable\n",
            b"1 pass\n2 pass\n3 pass\n",
            b"1 pass\n2 skip another\n3 pass\n",
            b"1 skip acceptable\n2 skip acceptable\n3 pass\n",
            b"1 fail expected=00 got=01\n2 skip acceptable\n3 pass\n",
            b"1 pass\n1 skip acceptable\n3 pass\n",
            b"1 pass\n2 skip acceptable\n3 unknown\n",
        ]:
            with self.subTest(malformed=malformed), self.assertRaises(SystemExit):
                self.vectors(malformed)


if __name__ == "__main__":
    unittest.main()
