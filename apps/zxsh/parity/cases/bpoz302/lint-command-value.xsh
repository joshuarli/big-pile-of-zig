type Item = {label: Str}

pure take(item: Item) -> Str {
  item.label
}

proc render(item: Item) {
  print (item.label) (take(item)) $item.label
}

render({label: "word"})
