var events = ""
proc source(label: Str, value: Set[Str]) [] -> Set[Str] {
  defer { events += "d" }
  events += label
  value
}
let left = set.from(["one", "two"])
let right = set.from(["two", "three"])
assert source("l", left) | source("r", right) == set.from(["one", "two", "three"])
assert events == "ldrd"
events = ""
assert source("l", left) & source("r", right) == set.from(["two"])
assert events == "ldrd"
events = ""
assert source("l", left) - source("r", right) == set.from(["one"])
assert events == "ldrd"
assert left == set.from(["one", "two"])
assert right == set.from(["two", "three"])
