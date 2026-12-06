let a = bytes.pack_le("x", 2)
let b = bytes.unpack_le(b"")
let d = bytes.repeat_prefix_count(b"a", pattern: "a")
let e = bytes.unpack_le(b"\x01", 1, 0, 2)
