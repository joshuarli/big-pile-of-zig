pure concatenate(chunks) { bytes.concat(chunks) }
assert bytes.concat([b"a\x00", b"\xFF"]) == b"a\x00\xFF"
assert bytes.concat([]) == b""
assert bytes.concat(chunks: [b"a", b"b"]) == b"ab"
assert concatenate([b"first", b"", b"second"]) == b"firstsecond"
