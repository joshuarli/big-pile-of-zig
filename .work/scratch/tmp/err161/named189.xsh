type Low = Int range 1..=5
type High = Int range 6..=10
let bounded = codec.decode_as("ini", "port=7", Map[Str, Union[Low, High]])?
let n: High = 7
assert bounded["port"] == n
