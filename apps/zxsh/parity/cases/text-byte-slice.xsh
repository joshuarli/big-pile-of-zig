pure pick(value) -> Str { value ?? "" }
proc slice(word: Str) [] -> Str { pick(word.byte_slice(0)) }
assert slice("alpha") == "alpha"
assert "aéz".byte_slice(1, 2) == "é"
assert "aéz".byte_slice(length: 2, offset: 1) == "é"
assert "aéz".byte_slice(3, 9223372036854775807) == "z"
assert "aéz".byte_slice(4) == ""
assert "aéz".byte_slice(0, 0) == ""
print ${"abcdef".byte_slice(3)}
