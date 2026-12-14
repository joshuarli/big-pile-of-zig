let base: Map[List[Int]] = {a: [1]}
let pushed = base.push("a", 2).push("b", 3)
let removed = pushed.remove("a")
print ${base["a"].len()} ${pushed["a"].len()} ${pushed["b"][0]} ${removed.len()}
let same = base.remove("zzz")
print ${same.len()}
