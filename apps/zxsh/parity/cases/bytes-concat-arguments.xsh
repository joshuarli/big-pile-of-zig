let missing = bytes.concat()
let unknown = bytes.concat(values: [b"a"])
let extra = bytes.concat(chunks: [b"a"], [b"b"])
let duplicate = bytes.concat([b"a"], chunks: [b"b"])
