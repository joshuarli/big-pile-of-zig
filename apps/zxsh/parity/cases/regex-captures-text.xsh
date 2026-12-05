# Based on tests/xsh/stdlib/text.xsh and tests/xsh/stdlib/regex.xsh.
let re = rx"^(é)?(文)(a*)$"
assert re.captures("é文") == ["é文", "é", "文", ""]
assert re.captures("文a") == ["文a", "", "文", "a"]
assert re.captures("nothing").is_empty()
print "captures match"
