let input = [0, 65, 255]
assert bytes.from_ints(input)? == b"\x00A\xff"
assert bytes.from_ints(values: [])? == b""
assert bytes.from_ints([-1]) is Err(_)
let invalid = bytes.from_ints([256])
match invalid { Err(problem) => print $problem.message; Ok(_) => print "unexpected byte" }
