pure pick(value) -> UInt { value ?? 0 }
proc decode(text: Str) [] -> UInt { pick(text.parse_uint()) }
let signed: Int? = 5
let unsigned: UInt = 11
assert decode(" 19 ") == 19
assert decode("wrong") == 0
assert decode("9223372036854775807") == 9223372036854775807
assert decode("9223372036854775808") == 0
assert pick(null) == 0
assert pick(unsigned) == 11
assert pick(signed) == 5
assert pick("12".parse_int()) == 12
if let Err(problem) = "+".parse_uint() { print ${problem.message} }
print ${pick("-6".parse_uint())}
