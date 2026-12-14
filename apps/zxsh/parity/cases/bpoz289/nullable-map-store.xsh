type Entry = {index: Int?}
proc entries(values: Map[Int], names: List[Str]) [error] -> Result[List[Entry]] {
  let rows: List[Entry] = collect {
    for name in names {
      var index = null
      if name in values { index = values.get(name)? }
      yield {index: index}
    }
  }
  Ok(rows)
}
let rows = entries({a: 1}, ["a", "b"])?
print (rows[0].index ?? 0) (rows[1].index ?? 0)
