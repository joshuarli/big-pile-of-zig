# A variable that begins as `null` takes the item type of the optional that it
# is stored in, also from the branch of an `if`.
proc walk(items: List[Bytes]) -> Result[Unit, Error] {
  var last = null
  var seen: Bytes? = null
  for item in items {
    let before: Bytes? = if item == b"c" { items[-3] } else { last }
    let either: Bytes? = if item == b"a" { null } else if item == b"b" { items[0] } else { last }
    let plain: Bytes? = last
    seen = if item == b"a" { last } else { item }
    print f"{before == null} {either == null} {plain == null} {seen == null}"
    seen = last
    last = item
  }
}
walk([b"a", b"b", b"c"])?
