proc source(n: Int) [io] -> List[Int] { print f"source:{n}"; [n, n + 1] }
proc keep(n: Int) [io] -> Bool { print f"keep:{n}"; n != 2 }
let pairs = [f"{x}:{y}" for x in [1, 2] if keep(x) for y in source(x) if y > 1]
assert pairs == ["1:2"]
let none: List[Int] = []
let empty = [x + y for x in [1, 2] for y in none]
assert empty == []
let x = 99
let nested = [x + y for x in [1, 2] for y in [x, 4]]
assert nested == [2, 5, 4, 6]
assert x == 99
let packages = [{name: "first", build: {jobs: [1, 2]}}, {name: "second", build: {jobs: [3, 4]}}]
let selected = [f"{label}:{job}" for {name: label, build: {jobs, ..}, ..} in packages if label != "first" for job in jobs if 2 < job and job <= 4]
assert selected == ["second:3", "second:4"]
