proc overlap(left: List[Str], right: List[Str]) -> List[Str] {
  var values = [item for item in left if item in right]
  return values
}
