let values = set.from(["a"])
print "must not run"
let a = values.add(other: "a")
let b = values.remove("a", item: "a")
let c = values.len(item: 1)
