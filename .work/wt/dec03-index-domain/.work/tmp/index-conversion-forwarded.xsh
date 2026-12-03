pure first(values) -> Bytes { values[0] }
pure second(values) -> Bytes { values[1] }
pure paths(values) -> Result[List[Path]] {
  let _ = first(values)
  let _ = second(values)
  [item as Path for item in values]
}
assert paths([b"one", b"two"])?.len() == 2
