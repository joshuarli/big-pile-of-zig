pure paths(values) -> Result[List[Path]] { [item as Path for item in values] }
pure forward(values) -> Result[List[Path]] { paths(values)? }
let _ = forward([1])?
