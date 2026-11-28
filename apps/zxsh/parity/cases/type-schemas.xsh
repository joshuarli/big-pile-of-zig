type Point = {x: Int, label: Str = "p", tags: List[Str] = []}
let a = Point(1)
let b = Point(x: 3, tags: ["t"])
print ${a.x} $a.label ${a.tags.len()} ${b.tags.len()}
type Word = Union[Int, Str]
type Words = List[Word]
let w: Words = [1, "a"]
type Pair = {left: Int, right: Str}
let p = Pair(1, "r")
let q: Pair = {left: 2, right: "s"}
pure sum(first: Int, second: Int = 10, third: Int = 100) -> Int { first + second + third }
print ${w.len()} ${p.left} $q.right ${sum(1)} ${sum(1, 2)} ${sum(third: 3, first: 4)} ${sum(1, third: 5)}
let later = Late(x: 7)
type Late = {x: Int}
assert Pair(left: 1, right: "r") == p
print ${later.x}
