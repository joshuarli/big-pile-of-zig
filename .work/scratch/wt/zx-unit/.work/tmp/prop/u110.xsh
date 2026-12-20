pure f(s: Str) -> Int { s.parse_int()? }
proc g() [process] -> Int { f("x") }
print ${g()}
