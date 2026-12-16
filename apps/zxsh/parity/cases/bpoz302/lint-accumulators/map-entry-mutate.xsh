var counts: Map[Int] = {a: 1, b: 2}
for key in counts.keys() {
  let count = counts.get(key)?
  let changed = if true { counts["b"] = 9; 0 } else { 0 }
  print f"{key}={count}"
  let _ = changed
}
