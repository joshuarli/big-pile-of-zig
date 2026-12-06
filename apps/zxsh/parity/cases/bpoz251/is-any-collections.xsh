proc show(values: List[Bool]) [io] {
  for v in values { print ${v} }
}
let fields: Any = {first: 1, second: 2}
let mixed: Any = {first: 1, second: "two"}
let positive: Any = {[1]: "one", [2]: "two"}
let negative: Any = {[-1]: "negative"}
let plain: Map[Str] = {a: "x"}
let held: Any = plain
let nested: Any = {a: {b: 1}}
let words: Any = ["a"]
let rec: Any = {path: p"a", name: "n"}
show([fields is Map[Int], fields is Map[Int, Int], mixed is Map[Int], positive is Map[UInt, Str], negative is Map[UInt, Str]])
print "--"
show([held is Map[Str], held is Map[Int], nested is Map[Map[Int]], words is Map[Str], rec is Map[Any], fields is Map[Any], held is Map[Str, Str], positive is Map[Int, Str]])
print "--"
let unique: Any = set.from([1, 2])
let signed: Any = set.from([-1, 2])
let words: Any = set.from(["a"])
let list: Any = [1, 2]
show([unique is Set[UInt], signed is Set[UInt], signed is Set[Int], words is Set[Str], words is Set[Int], list is Set[Int], unique is List[Int]])
