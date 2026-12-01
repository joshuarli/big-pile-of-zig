let empty: Map[Int] = {}
var values = {["a"]: 1, ["b"]: 2, ["a"]: 3}
let snapshot = values
values = {["c"]: 4}
print ${empty.len()} ${snapshot.len()} ${values.len()}
