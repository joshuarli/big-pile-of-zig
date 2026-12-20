pure widen(n: UInt, unused: Bool) -> Int? { n }
pure present(reply: Result[UInt, Error]) -> Int? {
  if let Ok(found) = reply { found } else { null }
}
pure use_it(i: Int?) -> Int { i ?? -1 }
let last = "9223372036854775807".parse_uint()?
let assigned: Int? = last
assert assigned == 9223372036854775807
assert use_it(last) == 9223372036854775807
assert widen(0, false) == 0
assert present(Ok(last)) == 9223372036854775807
assert present("9223372036854775808".parse_uint()) == null
assert present("18446744073709551615".parse_uint()) == null
