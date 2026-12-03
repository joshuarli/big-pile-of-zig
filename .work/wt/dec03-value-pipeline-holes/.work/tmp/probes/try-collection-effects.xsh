proc mark(value: Int) [io] -> Int { print ${value}; value }
let result: Result[List[Int]] = try { [mark(item) for item in [1, 2]] }
let _ = result
