pure paths(values) -> Result[List[Path]] { [item as Path for item in values] }
let _ = paths([b"a\x00b"])?
