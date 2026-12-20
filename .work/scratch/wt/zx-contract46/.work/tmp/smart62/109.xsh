pure widen(n: UInt) -> Int? { n }; print (widen("9223372036854775808".parse_uint()?) ?? -1)
