pure f(x: Any) -> List[Any] {
  let empty = []
  let items = x.require(List[Any]) ?? empty
  items
}
assert f(3).is_empty()
