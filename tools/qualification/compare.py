#!/usr/bin/env python3
"""Compare every result against the exact generated protocol's record count."""

import re
import sys
from collections import Counter
from pathlib import Path


def read(path):
    raw = Path(path).read_bytes()
    if not raw or not raw.endswith(b"\n"):
        raise SystemExit(f"compare: empty or incomplete file: {path}")
    return raw.split(b"\n")[:-1]


def protocol(path, vectors):
    lines = read(path)
    if vectors:
        lines = [line for line in lines if line and not line.startswith(b"#")]
    elif any(not line or line.startswith((b"#", b"skip ")) for line in lines):
        raise SystemExit("compare: differential protocol must contain only case rows")
    if not lines:
        raise SystemExit("compare: empty protocol")
    return lines


def rows(path, expected_count):
    lines = read(path)
    if len(lines) != expected_count:
        raise SystemExit(
            f"compare: record count differs: {path}={len(lines)} "
            f"protocol={expected_count}"
        )
    for index, line in enumerate(lines, 1):
        fields = line.split(b" ")
        if len(fields) < 2 or fields[0] != str(index).encode("ascii") or b"" in fields:
            raise SystemExit(f"compare: malformed or nonsequential result: {path}:{index}")
        yield fields


def summary(mode, path, input_path):
    inputs = protocol(input_path, vectors=True)
    counts = Counter()
    for index, (fields, case) in enumerate(zip(rows(path, len(inputs)), inputs), 1):
        status = fields[1]
        parts = case.split()
        if not parts:
            raise SystemExit(f"compare: malformed protocol row: {input_path}:{index}")
        if parts[0] == b"skip":
            valid = len(parts) >= 2 and fields[1:] == [b"skip", parts[1]]
        elif status == b"pass":
            valid = len(fields) == 2
        elif status == b"fail":
            valid = (len(fields) == 4 and fields[2].startswith(b"expected=")
                     and fields[3].startswith(b"got="))
        else:
            valid = False
        if not valid:
            raise SystemExit(f"compare: malformed or unexpected vector result: {path}:{index}")
        counts[status] += 1
        if status == b"fail":
            print("compare: " + b" ".join(fields).decode("ascii"), file=sys.stderr)
    print(f"qualification: {mode} results pass={counts[b'pass']} fail={counts[b'fail']} skip={counts[b'skip']}")
    if counts[b"fail"] or counts[b"pass"] == 0:
        raise SystemExit(1)


# Both drivers emit one canonical result: accept, reject, a dash for an
# empty byte string, or lower-case hex containing whole bytes.
RESULT = re.compile(rb"(?:accept|reject|-|(?:[0-9a-f]{2})+)")


def differential(left_path, right_path, input_path):
    total = len(protocol(input_path, vectors=False))
    counts = Counter()
    for index, (native, oracle) in enumerate(zip(rows(left_path, total), rows(right_path, total)), 1):
        if any(len(fields) != 2 or RESULT.fullmatch(fields[1]) is None
               for fields in (native, oracle)):
            raise SystemExit(f"compare: malformed differential result at case {index}")
        if native[1] == oracle[1]:
            counts["agree"] += 1
        else:
            counts["disagree"] += 1
            if counts["disagree"] <= 10:
                print(f"compare: case={index} native={native[1]!r} graviola={oracle[1]!r}",
                      file=sys.stderr)
    print(
        f"qualification: differential results agree={counts['agree']} "
        f"disagree={counts['disagree']} total={total}"
    )
    if counts["disagree"] or counts["agree"] != total:
        raise SystemExit(1)


def self_test():
    """Check the result admission and exact-byte comparator without providers."""
    import contextlib
    import io
    import tempfile
    import unittest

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
                differential(native, oracle, inputs)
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
                summary("vectors", native, inputs)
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

    suite = unittest.defaultTestLoader.loadTestsFromTestCase(ComparisonTests)
    if not unittest.TextTestRunner().run(suite).wasSuccessful():
        raise SystemExit(1)


if __name__ == "__main__":
    mode = sys.argv[1] if len(sys.argv) > 1 else ""
    if mode == "self-test" and len(sys.argv) == 2:
        self_test()
    elif mode == "vectors" and len(sys.argv) == 4:
        summary("vectors", sys.argv[2], sys.argv[3])
    elif mode == "differential" and len(sys.argv) == 5:
        differential(sys.argv[2], sys.argv[3], sys.argv[4])
    else:
        raise SystemExit("usage: compare.py self-test | vectors RESULTS INPUT | differential NATIVE ORACLE INPUT")
