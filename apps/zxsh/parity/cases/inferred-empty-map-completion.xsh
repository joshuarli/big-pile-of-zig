pure choose(empty: Bool) {
  if empty { return map.empty() }
  {["x"]: 2}
}
print ${choose(true).len()} ${choose(false)["x"]}
