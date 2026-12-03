pure tail_paths(values) -> Result[List[Path]] { [item as Path for item in values[1..]] }
let _ = tail_paths([1, 2])
