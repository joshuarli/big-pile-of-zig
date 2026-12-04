pure has(item, container) {
  item in container
}

pure lacks(item, container) {
  item not in container
}

pure first_unknown(items, known: List[Str]) {
  for item in items {
    guard item in known else {
      return item
    }
  }
  "none"
}

enum First: Str { FirstBuild = "build", FirstRun = "run" }

let unsigned: Map[UInt, Int] = {[1]: 7}
let signed: Map[Int, Str] = {[-1]: "negative"}
let missing = first_unknown(["a", "b"], ["a"])
print ${has(FirstBuild, [FirstBuild])} ${lacks(FirstRun, [FirstBuild])}
print ${has(7, [7, 8])} ${has(2, set.from([1, 2]))} ${has("key", {key: null})}
print ${has(-1, signed)} ${has(1, unsigned)} ${lacks(0, unsigned)}
print ${has("key", "a key")} ${has(b"bc", b"abcd")} ${has(p"/xsh", p"/xsh/bin")}
print $missing
let counts: List[UInt] = [1, 2]
let negative = 0 - 1
print ${negative in counts} ${has(-1, counts)}
