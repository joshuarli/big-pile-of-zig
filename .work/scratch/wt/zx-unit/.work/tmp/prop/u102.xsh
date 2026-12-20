pure read(s: Str) { s.parse_int()? }
assert read("4") + 1 == 5
print ${read("bad")}
