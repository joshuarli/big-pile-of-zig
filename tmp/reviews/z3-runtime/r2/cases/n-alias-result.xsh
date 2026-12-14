proc wrap(v: List[Int]) -> Result[List[Int]] { Ok(v) }
var cur = [1]
let held = wrap(cur)?
cur = [2]
let again = wrap(cur)?
cur = [3]
print (held[0]) (again[0]) (cur[0])
