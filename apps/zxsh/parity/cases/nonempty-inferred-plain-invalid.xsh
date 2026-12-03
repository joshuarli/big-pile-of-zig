pure validated(values: NonEmpty[Int]) -> Int { values.len() }
let ordinary = [1]
let _ = validated(ordinary)
