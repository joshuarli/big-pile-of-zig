proc operand(value: Int) [] -> Int { print $value; value }
test.eq(right: operand(7), left: operand(7))?
test.ne(operand(2), operand(3))?
let failed = test.eq("left", "right")
test.error_kind(failed, "AssertionError.Failed")?
if let Err(.Failed {message: detail}) = failed { print $detail }
let custom = test.ne(message: "same items", right: [1, 2], left: [1, 2])
if let Err(.Failed {message: detail}) = custom { print $detail }
test.eq([{item: 4}], [{item: 4}])?
