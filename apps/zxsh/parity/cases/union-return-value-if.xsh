pure item(flag: Bool) -> Union[Int, Str] { if flag { 1 } else { "a" } }
pure early(flag: Bool) -> Union[Int, Str] { return if flag { 1 } else { "a" } }
pure chained(flag: Bool, other: Bool) -> Union[Int, Str] { if flag { 1 } else if other { "a" } else { 2 } }
assert item(true) is Int
assert item(false) is Str
assert early(true) is Int
assert early(false) is Str
assert chained(false, false) is Int
assert chained(false, true) is Str
print "ok"
