# café
var values: List[Int] = [1, 2, 3]
values = [@values[..1], 8, @values[2..]] # keep
print values.len()
var counts: List[Int] = [1, 2]
counts = [@counts[..0], 7, @counts[1..]]
print counts.len()
