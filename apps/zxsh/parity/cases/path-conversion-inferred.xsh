pure paths(values) -> Result[List[Path]] { [item as Path for item in values] }
let first = paths([b"one"])?
let second = paths(["two"])?
print $first.len()
print $second.len()
