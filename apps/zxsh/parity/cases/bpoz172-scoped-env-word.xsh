var order: List[Str] = []
proc overlay(item: Str) [] -> Str {
  order += [item]
  item
}
env ({BPOZ172_FIRST: overlay("one"), BPOZ172_SECOND: overlay("two")}) {
  print e"BPOZ172_FIRST"? e"BPOZ172_SECOND"?
}
print ${order.join(",")}
