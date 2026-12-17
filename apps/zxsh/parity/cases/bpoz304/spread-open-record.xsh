type Item = {name: Str, list: List[Int], extra: Int}
proc main() {
  let base = {name: "x", list: []}
  let first = {...base, extra: 1}
  var items: List[Item] = []
  items += [{...base, extra: 2}]
  print f"{first.name} {items.len()}"
}
