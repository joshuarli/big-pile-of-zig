pure tail_paths(values) -> Result[List[Path]] { [item as Path for item in values[1..]] }
let bytes_tail = tail_paths([b"one", b"two"])?
let text_tail = tail_paths(["one", "two"])?
print $bytes_tail.len()
print $text_tail.len()
