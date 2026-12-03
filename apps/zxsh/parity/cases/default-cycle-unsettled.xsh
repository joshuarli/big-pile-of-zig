# An earlier expression participates in the origin map.
let earlier = 2 * 3

pure left(value = middle()) { value }
pure independent(value: Int = 2) -> Int { value + 1 }
pure middle(value = next()) { value }
pure next(value = last()) { value }
pure last(value = left()) { value }

print ${left(5)} ${independent()} ${middle(7)}
