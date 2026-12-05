let a = range(3).collect()
print ${a.len()} ${a[0]} ${a[2]}
let b = range(5, 2).collect()
print ${b.len()} ${b == [5, 4, 3]}
for x in range(-2, 1).collect() { print $x }
let c: List[Int] = range(1, 3).collect()
print ${c == [1, 2]}
let empty = range(4, 4).collect()
print ${empty.len()}
pure total(limit: Int) -> Int {
  var sum = 0
  for x in range(limit).collect() { sum += x }
  sum
}
print ${total(5)}
