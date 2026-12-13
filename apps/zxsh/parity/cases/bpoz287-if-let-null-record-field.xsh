type Row = {x: Int}
type MaybeX = {x: Int?}
pure pick(row: Row?) -> MaybeX {
  {x: if let present = row { present.x } else { null }}
}
assert pick({x: 2}).x == 2
assert pick(null).x == null
