let dynamic = regex.compile("[0-9]+")?
print ${dynamic.matches("a42")}
print ${json.encode(dynamic.captures("a42b"))?}
print ${dynamic.replace("a1b22", with: "#")}
print ${json.encode(dynamic.find("a1b22"))?}
let flagged = regex.compile("(?i)^ab$")?
print ${flagged.matches("AB")}
print ${regex.compile("^[0-9a-f]{8}\n$")?.matches("0123abcd\n")}
assert !regex.compile(r"\d{2}:\d{2}")?.matches("1:2")
test.error_kind(regex.compile("("), "regex-compile")?
test.error_kind(regex.compile("["), "regex-compile")?
test.error_kind(regex.compile("a{2,1}"), "regex-compile")?
test.error_kind(regex.compile("(?=a)"), "regex-compile")?
pure pick(pattern: Str) -> Result[Regex] { regex.compile(pattern) }
print ${pick("^z")?.matches("zz")}
print "done"
