pure accepts(values: NonEmpty[Int]) -> Int { values.len() }
pure from_list(values: List[Int]) -> Int { accepts(values) }
let _ = from_list([1])
