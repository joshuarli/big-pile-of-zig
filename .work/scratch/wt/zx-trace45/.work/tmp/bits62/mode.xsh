let mode: UInt? = 0o100755
let missing: UInt? = null
let entries = [{path: "a", mode: mode}, {path: "b", mode: missing}]
assert ((entries |> where .path == "a")[0].mode ?? 0).bit_and(0o777) == 0o755
let mask: UInt = 4611686018427387904
let top: UInt = 9223372036854775807
let bits: Int = (entries[1].mode ?? 0).bit_or(mask: mask)
assert bits == mask
assert top.clear_bits(mask) == 4611686018427387903
assert bits.bit_and(top) == mask
