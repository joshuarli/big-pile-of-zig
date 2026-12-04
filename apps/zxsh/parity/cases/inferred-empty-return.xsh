pure values(empty: Bool) {
  if empty { return [] }
  [2, 3]
}
print ${values(true).len()} ${values(false)[1]}
