pure first(values) -> Bytes { values[0] }
let value: Map[Int, Bytes] = {[0]: b"one"}
assert first(value) == b"one"
