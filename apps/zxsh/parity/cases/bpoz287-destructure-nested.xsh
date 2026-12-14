type Row = {reading: Int?, id: Int}
type Entry = {row: Row}

pure read(entry: Entry) -> Int {
  if entry.row.reading != null {
    let {row: {reading: amount, ..}} = entry
    amount + 1
  } else {
    0
  }
}

assert read({row: {reading: 4, id: 3}}) == 5
assert read({row: {reading: null, id: 3}}) == 0
