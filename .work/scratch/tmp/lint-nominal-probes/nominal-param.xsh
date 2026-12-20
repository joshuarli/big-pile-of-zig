nominal type Rec = {x: Int}
pure f(value: Rec) -> Int { value.x }
print ${f(Rec(x: 1))}
