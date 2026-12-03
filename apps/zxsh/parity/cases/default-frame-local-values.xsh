var text = "first"
pure choose(value = { let x = text + "!"; x }, count = { let n = 2; n }) -> Str { f"{value} {count}" }
pure caller() -> Str { let y = "caller"; y + ":" + choose() }
print ${caller()}
text = "next"
print ${choose(count: 8)}
print ${choose("supplied", 9)}
