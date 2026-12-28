#!/usr/bin/env python3
"""Read an exact BPOZ-11 proof ZIP. Independently evaluate its HKDF rows."""
import collections
import hashlib
import hmac
import sys
import zipfile


def decode(value):
    return b"" if value == b"-" else bytes.fromhex(value.decode())


def result(value):
    return value if value in (b"accept", b"reject") else decode(value)


def hkdf(kind, ikm, salt, info, length):
    algo = "sha" + kind[4:].decode()
    size = hashlib.new(algo).digest_size
    if length > 255 * size:
        return b"reject"
    prk = hmac.digest(salt or bytes(size), ikm, algo)
    previous = b""
    output = bytearray()
    for counter in range(1, (length + size - 1) // size + 1):
        previous = hmac.digest(prk, previous + info + bytes([counter]), algo)
        output.extend(previous)
    return bytes(output[:length])


with zipfile.ZipFile(sys.argv[1]) as archive:
    native_rows = archive.read("native-results.txt").splitlines()
    oracle_rows = archive.read("graviola-results.txt").splitlines()
    inputs = archive.read("differential.txt").splitlines()
    assert len(native_rows) == len(oracle_rows) == len(inputs) == 3611
    counts = collections.Counter()
    mismatches = []
    for index, (native, oracle, case) in enumerate(zip(native_rows, oracle_rows, inputs), 1):
        row = str(index).encode()
        assert native.split()[0] == oracle.split()[0] == row
        if native != oracle:
            mismatches.append(index)
        fields = case.split()
        if fields[0] not in (b"hkdf256", b"hkdf512"):
            continue
        kind, ikm, salt, info, length = fields
        expected = hkdf(kind, decode(ikm), decode(salt), decode(info), int(length))
        left, right = result(native.split()[1]), result(oracle.split()[1])
        counts[(kind.decode(), left == expected, right == expected)] += 1
        if left != right:
            print(index, kind.decode(), len(left), len(right), len(expected),
                  left == expected, right == b"reject", hashlib.sha256(expected).hexdigest())
    print("exact mismatches:", mismatches)
    print("HKDF counts:", sorted(counts.items()))

for kind in (b"hkdf256", b"hkdf512"):
    size = hashlib.new("sha" + kind[4:].decode()).digest_size
    for length in (0, 1, size, size + 1, 255 * size - 1, 255 * size, 255 * size + 1):
        expected = hkdf(kind, b"bpoz-11-hkdf-input", b"bpoz-11-hkdf-salt",
                        b"bpoz-11-hkdf-info", length)
        print(kind.decode(), length, "reject" if expected == b"reject"
              else hashlib.sha256(expected).hexdigest())
