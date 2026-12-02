pure counted(value) { [value, value] |> count { |item| item } }
assert (counted(7).get("7") ?? 0) == 2
assert (counted("name").get("name") ?? 0) == 2
assert (counted(true).get("true") ?? 0) == 2
let wide: UInt = 9223372036854775807
assert (counted(wide).get("9223372036854775807") ?? 0) == 2
