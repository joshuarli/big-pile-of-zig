type Entry = {index: Int?}
pure make(flag: Bool) -> Entry {
  var i = null
  if flag { i = 3 }
  {index: i}
}
print (make(true).index ?? 0)
print (make(false).index ?? 0)
