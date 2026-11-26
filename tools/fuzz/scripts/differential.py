#!/usr/bin/env python3
"""Differential codec fuzz lane.

Cross-checks this repository's gzip, zstd, xz, lzma and bzip2 decoders against
independent reference implementations (CPython's zlib/lzma/bz2 and the
standard library's zstd bindings). A seeded corpus is compressed with the
references, mutated for a bounded number of rounds, and every mutant is
decoded by both sides. A disagreement is minimized and reported; the process
exits nonzero when one is found.

The reference and the Zig harness are never the same implementation: the
harness decodes through `libs/compress`, while the references are the C
libraries CPython binds to. Both sides must accept or reject the same input,
and accepted inputs must decode to identical bytes.
"""

import argparse
import bz2
import gzip
import json
import lzma
import random
import struct
import subprocess
import sys
import zlib
from pathlib import Path
from typing import Any

try:
    from compression import zstd
except ImportError:
    print("differential: Python 3.14+ with compression.zstd is required", file=sys.stderr)
    raise SystemExit(2)

CODECS = ("gzip", "zstd", "xz", "lzma", "bzip2")
CODEC_IDS = {name: index for index, name in enumerate(CODECS)}
MAX_STREAM = 1 << 20
DECODE_CAP = 4 << 20


def payloads() -> list[bytes]:
    """Deterministic seed payloads, not dependent on host state."""
    rng = random.Random(0x4250575A)
    return [
        b"",
        b"x",
        b"hello world",
        b"abcabcabc" * 17,
        bytes(range(256)),
        bytes(rng.randrange(256) for _ in range(4096)),
        b"the quick brown fox jumps over the lazy dog.\n" * 200,
    ]


def reference_encode(codec: str, payload: bytes) -> bytes:
    if codec == "gzip":
        return gzip.compress(payload, mtime=0)
    if codec == "zstd":
        return zstd.compress(payload)
    if codec == "xz":
        return lzma.compress(payload, format=lzma.FORMAT_XZ, preset=6)
    if codec == "lzma":
        return lzma.compress(payload, format=lzma.FORMAT_ALONE, preset=6)
    return bz2.compress(payload, compresslevel=9)


def reference_decoder(codec: str) -> Any:
    if codec == "gzip":
        return zlib.decompressobj(31)
    if codec == "zstd":
        return zstd.ZstdDecompressor()
    if codec in ("xz", "lzma"):
        fmt = lzma.FORMAT_XZ if codec == "xz" else lzma.FORMAT_ALONE
        return lzma.LZMADecompressor(format=fmt)
    return bz2.BZ2Decompressor()


def reference_decode(codec: str, data: bytes) -> tuple[bool, bytes | str]:
    """Return (accepted, bytes-or-error-name).

    The contract is the reference decoder's own: decode the first complete
    stream. Bytes after the first stream's end are outside that stream and are
    removed by `canonical` before either side decodes.
    """
    try:
        decoder = reference_decoder(codec)
        out = decoder.decompress(data, DECODE_CAP)
        if codec == "gzip":
            out += decoder.flush()
        if not decoder.eof or len(out) > DECODE_CAP:
            return False, "IncompleteOrTooLarge"
        return True, out
    except Exception as error:
        return False, type(error).__name__


def canonical(codec: str, data: bytes) -> bytes:
    """Trim bytes after the first complete stream, as the references do."""
    try:
        decoder = reference_decoder(codec)
        decoder.decompress(data, DECODE_CAP)
        if decoder.eof and decoder.unused_data:
            return data[: len(data) - len(decoder.unused_data)]
    except (ValueError, EOFError, OSError, zlib.error, lzma.LZMAError, zstd.ZstdError):
        return data
    return data


def encode_request(codec: str, inputs: list[bytes]) -> bytes:
    request = struct.pack("<I", len(inputs))
    for data in inputs:
        request += bytes((CODEC_IDS[codec],)) + struct.pack("<I", len(data)) + data
    return request


def decode_response(blob: bytes, expected: int) -> list[tuple[bool, bytes]]:
    results = []
    offset = 0
    for _ in range(expected):
        if len(blob) - offset < 5:
            raise RuntimeError("truncated harness result")
        status = blob[offset]
        length = struct.unpack_from("<I", blob, offset + 1)[0]
        offset += 5
        if length > DECODE_CAP or len(blob) - offset < length:
            raise RuntimeError("invalid harness result length")
        results.append((status == 0, blob[offset : offset + length]))
        offset += length
    return results


class Harness:
    def __init__(self, path: str | Path, planted: str | None = None) -> None:
        self.path = str(path)
        self.planted = planted

    def decode(self, codec: str, inputs: list[bytes]) -> list[tuple[bool, bytes]]:
        command = [self.path]
        if self.planted is not None:
            command.append("--plant-defect=" + self.planted)
        process = subprocess.run(
            command,
            input=encode_request(codec, inputs),
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=120,
        )
        if process.returncode != 0:
            raise RuntimeError("harness failed: " + process.stderr.decode("utf-8", "replace"))
        return decode_response(process.stdout, len(inputs))


def disagree(zig: tuple[bool, bytes], reference: tuple[bool, bytes | str]) -> bool:
    return zig[0] != reference[0] or (zig[0] and zig[1] != reference[1])


def mutate(data: bytes, rng: random.Random) -> bytes:
    if not data:
        return bytes(rng.randrange(256) for _ in range(rng.randint(1, 16)))
    op = rng.randrange(6)
    index = rng.randrange(len(data))
    if op == 0:
        return data[:index] + bytes((data[index] ^ (1 << rng.randrange(8)),)) + data[index + 1 :]
    if op == 1:
        return data[:index] + bytes((rng.randrange(256),)) + data[index + 1 :]
    if op == 2:
        return data[:index] + data[index + 1 :]
    if op == 3:
        return data[:index] + bytes((rng.randrange(256),)) + data[index:]
    if op == 4:
        return data[:rng.randrange(len(data))]
    return data[:index] + data[index:] + data[index:]


def check_inputs(harness: Harness, codec: str, inputs: list[bytes]) -> tuple[list[tuple[bytes, tuple[bool, bytes], tuple[bool, bytes | str]]], int]:
    """Return the disagreements and the number of strict comparisons made."""
    zig_results = harness.decode(codec, inputs)
    disagreements = []
    comparisons = 0
    for data, zig in zip(inputs, zig_results):
        reference = reference_decode(codec, data)
        comparisons += 1
        if disagree(zig, reference):
            disagreements.append((data, zig, reference))
    return disagreements, comparisons


def minimize(harness: Harness, codec: str, data: bytes, budget: int) -> tuple[bytes, int]:
    """Delta-debug a disagreement down to a small reproducer."""
    current = data
    evals = 0

    def still(blob: bytes) -> bool:
        nonlocal evals
        if not blob or evals >= budget:
            return False
        evals += 1
        zig = harness.decode(codec, [canonical(codec, blob)])[0]
        return disagree(zig, reference_decode(codec, blob))

    chunk = max(1, len(current) // 2)
    while chunk >= 1 and evals < budget:
        index = 0
        while index < len(current) and evals < budget:
            candidate = current[:index] + current[index + chunk :]
            if candidate and still(candidate):
                current = candidate
            else:
                index += chunk
        chunk //= 2

    for index in range(len(current)):
        if evals >= budget:
            break
        for value in (0, 0xFF):
            candidate = current[:index] + bytes((value,)) + current[index + 1 :]
            if still(candidate):
                current = candidate
                break
    return current, evals


def run(args: argparse.Namespace, harness: Harness) -> int:
    rng = random.Random(int(args.seed, 0))
    report = {
        "seed": args.seed,
        "rounds": args.rounds,
        "planted_defect": args.plant_defect,
        "codecs": {},
        "disagreements": [],
    }
    total_comparisons = 0
    disagreements_found = 0

    for codec in CODECS:
        seeds = [reference_encode(codec, payload) for payload in payloads()]
        donor = Path(__file__).resolve().parent.parent / "donor" / "inputs"
        if codec == "xz":
            fixture_dir = donor / "xz"
            seeds.extend([path.read_bytes() for path in sorted(fixture_dir.glob("*.xz"))[:8]])
        if codec == "zstd":
            fixture_dir = donor / "zstandard"
            seeds.extend([path.read_bytes() for path in sorted(fixture_dir.glob("*.zst"))[:8]])
        seeds = [seed for seed in seeds if 0 < len(seed) <= MAX_STREAM]

        cases = [canonical(codec, seed) for seed in seeds]
        for round_index in range(args.rounds):
            source = seeds[rng.randrange(len(seeds))]
            cases.append(canonical(codec, mutate(source, rng)))

        found, comparisons = check_inputs(harness, codec, cases)
        total_comparisons += comparisons
        report["codecs"][codec] = {
            "seeds": len(seeds),
            "mutations": args.rounds,
            "comparisons": comparisons,
            "disagreements": len(found),
        }
        for data, zig, reference in found[: args.max_reports]:
            minimized, evals = minimize(harness, codec, data, args.min_budget)
            entry = {
                "codec": codec,
                "original_hex": data.hex(),
                "minimized_hex": minimized.hex(),
                "minimize_evaluations": evals,
                "zig": {"accepted": zig[0], "detail": zig[1].hex() if zig[0] else zig[1].decode("utf-8", "replace")},
                "reference": {"accepted": reference[0], "detail": reference[1].hex() if reference[0] else reference[1]},
            }
            replay = harness.decode(codec, [canonical(codec, minimized)])[0]
            entry["reproduces"] = disagree(replay, reference_decode(codec, minimized))
            report["disagreements"].append(entry)
            disagreements_found += 1
            print(
                "differential: {} disagreement: {} -> {} bytes, reproduces={}".format(
                    codec, len(data), len(minimized), entry["reproduces"]
                )
            )

    report["total_comparisons"] = total_comparisons
    report["total_disagreements"] = disagreements_found
    report["result"] = "disagree" if disagreements_found else "agree"
    Path(args.report).parent.mkdir(parents=True, exist_ok=True)
    Path(args.report).write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(
        "differential: {} codecs, {} comparisons, {} disagreements, report {}".format(
            len(CODECS), total_comparisons, disagreements_found, args.report
        )
    )
    return 1 if disagreements_found else 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--harness", required=True)
    parser.add_argument("--rounds", type=int, default=160)
    parser.add_argument("--seed", default="0x4242505a57")
    parser.add_argument("--report", default=".work/tmp/fuzz/differential-report.json")
    parser.add_argument("--plant-defect", choices=CODECS)
    parser.add_argument("--min-budget", type=int, default=120)
    parser.add_argument("--max-reports", type=int, default=2)
    args = parser.parse_args()
    if args.rounds < 0 or args.min_budget < 0:
        parser.error("budgets cannot be negative")
    return run(args, Harness(args.harness, args.plant_defect))


if __name__ == "__main__":
    raise SystemExit(main())
