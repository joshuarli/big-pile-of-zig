pure f(x: Any) -> List[Str] {
  let empty = []
  let a = x.require(List[Int]) ?? empty
  x.require(List[Str]) ?? empty
}
