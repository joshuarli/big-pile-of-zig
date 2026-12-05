var total = 0
var names = ["a"]
var counts = {seen: 0}
for row in [3, -1, 4] {
  total += row when row > 0
  names[0] = f"row {row}" unless row > 0
  counts.seen = row when row == 4
}
print $total
print ${names[0]}
print ${counts.seen}
