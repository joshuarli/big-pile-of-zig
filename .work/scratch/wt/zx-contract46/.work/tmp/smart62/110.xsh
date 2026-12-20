pure widen(n: UInt) -> Int? { n }; print (widen("18446744073709551615".parse_uint()?) ?? -1)
