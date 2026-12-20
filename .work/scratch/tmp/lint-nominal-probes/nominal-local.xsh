nominal type Rec = {x: Int}
pure f() -> Int { let value = Rec(x: 1)
 value.x }
print ${f()}
