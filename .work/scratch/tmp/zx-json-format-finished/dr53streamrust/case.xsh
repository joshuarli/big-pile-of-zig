stream nums() [] -> Stream[Int] { yield @[1, 2] }
let row = {a: nums()}
for key in ["a"] { let x = row[key] }
