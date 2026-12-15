type Parent = {target: Path?, state: Str}
pure parent_of(n: Int) -> Parent { if n > 0 { {target: p"../dev/real", state: "o"} } else { {target: null, state: "d"} } }
let parent = parent_of(1)
assert parent.target?.display() == "../dev/real"
let none = parent_of(0)
print (none.target?.display() ?? "absent")
print (parent.target?.display() ?? "absent")
let t: Path? = p"x/y"
print (t?.display() ?? "absent")
let s: Str? = "abc"
print (s?.byte_len() ?? 0)
type R2 = {s: Str?}
let r: R2 = {s: "q"}
print (r.s?.byte_len() ?? 0)
