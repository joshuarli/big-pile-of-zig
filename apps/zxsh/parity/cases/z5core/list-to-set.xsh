let xs = [3, 1, 3, 2, 1]
let s: Set[Int] = xs.to_set()
print (s.len())
print (2 in s)
print (5 in s)
let words = ["b", "a", "b"].to_set()
print (words.len())
for w in words.to_list() { print $w }
let empty: List[Int] = []
print (empty.to_set().is_empty())
proc uniq(items: List[Str]) -> Int { items.to_set().len() }
print (uniq(["x", "y", "x"]))
