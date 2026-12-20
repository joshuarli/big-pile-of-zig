pure conflict(x: Any) -> List[Str] {
  let empty = []
  let ints = x.require(List[Int]) ?? empty
  x.require(List[Str]) ?? empty
}
