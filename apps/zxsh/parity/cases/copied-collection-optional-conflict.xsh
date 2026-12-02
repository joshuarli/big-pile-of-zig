pure replace(value, replacement) { var local = value; local = replacement; local }
let optional: List[Int]? = [2]
let _ = replace([1], optional)
