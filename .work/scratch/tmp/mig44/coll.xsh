pure combine(left: Str, right: Str) -> Str { left + right }
proc build(items: List[Str]) -> List[Str] {
  var kept: List[Str] = []
  for item in items {
    kept = kept.push(combine(item, "this string is long enough to wrap the generated call"))
  }
  kept
}
