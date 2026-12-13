type Row = {x: Int}

pure pick(row: Row?, limit: Int) -> Int? {
  let value = if let present = row { if present.x < limit { limit } else { present.x } } else { null }
  value
}

let valid: Row? = {x: 2}
let absent: Row? = null
assert pick(valid, 4) == 4
assert pick(absent, 4) == null
let fallback = if let row = valid { null } else { {x: 5} }
assert fallback == null
let chosen = if let row = absent { null } else { {x: 5} }
assert (chosen?.x ?? 0) == 5
