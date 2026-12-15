pure width(field: Str) -> Int {
  let columns = field as Int
  columns * 2
}

proc quiet(field: Str) [io] -> Int {
  let columns = field as Int
  print $columns
  columns
}

print ${width("4")} ${quiet("4")}
