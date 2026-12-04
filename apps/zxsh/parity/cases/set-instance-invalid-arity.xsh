let values = set.from(["a"])
print "must not run"
let a = values.add()
let b = values.remove("a", "b")
let c = values.to_list(1)
