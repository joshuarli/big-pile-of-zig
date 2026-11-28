let grid = [[1, 2, 3], [4], []]
print f"{grid[0][2]} {grid[-1].len()} {grid[1][-1]} {grid.len()}"
var total = 0
for row in grid {
  for cell in row {
    total += cell
  }
}
let flags: List[Bool] = [true, false]
let words = ["a", "b"]
for word in words {
  print $word
}
print f"{total} {flags[1]} {words[-2]}"
assert grid[2] == []
assert grid != [[1, 2, 3], [4]]
assert [[1], []] == [[1], []]
print ${grid[1][3]}
