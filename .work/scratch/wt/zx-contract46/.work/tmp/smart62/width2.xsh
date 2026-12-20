pure widen(n: UInt, unused: Bool) -> Int? { n }
pure checked(n: UInt) -> Result[UInt, Error] { Ok(n) }
pure present(reply: Result[UInt, Error]) -> Int? {
  if let Ok(found) = reply { found } else { null }
}
pure use_it(i: Int?) -> Int { i ?? -1 }
let last: UInt = "9223372036854775807".parse_uint()?
let assigned: Int? = last
assert assigned == 9223372036854775807
assert use_it(last) == 9223372036854775807
assert widen(0, false) == 0
assert present(checked(last)) == 9223372036854775807
assert "9223372036854775808".parse_uint() is Err(_)
assert "18446744073709551615".parse_uint() is Err(_)
