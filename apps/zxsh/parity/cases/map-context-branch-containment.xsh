pure choose(cond: Bool, table: Map[Int]) -> Map[Int] {
  let result = if cond { table } else { let unrelated = [1]; {} }
  result
}
let table: Map[Int] = {["k"]: 1}
print ${choose(false, table).len()} ${choose(true, table).len()}
