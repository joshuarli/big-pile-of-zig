proc walk(items: List[Bytes]) -> Result[Unit, Error] {
  var last = null
  for item in items {
    let before: Str? = if item == b"b" { "x" } else { last }
    last = item
    print f"{before == null}"
  }
}
walk([b"a"])?
