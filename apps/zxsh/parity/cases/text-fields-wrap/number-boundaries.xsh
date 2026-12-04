assert 1.5.format_number("f")? == "1.500000"
assert (-1.0).format_number("u", precision: 0)? == "18446744073709551615"
assert 15.0.format_number("x", precision: 4)? == "000f"
assert 255.0.format_number("o", precision: 1)? == "377"
test.error_kind(1.0.format_number("f", precision: 1000001), "text-format-number")
test.error_kind(1e30.format_number("d"), "text-format-number")
test.error_kind(1.0.format_number(""), "text-format-number")
print "ok"
