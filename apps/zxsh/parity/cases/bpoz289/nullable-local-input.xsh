pure select(value, flag: Bool) -> Str? {
  var item = null
  if flag { item = value }
  item
}
print (select("ok", true) ?? "missing")
