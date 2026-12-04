proc inspect(flag: Bool) -> Unit {
  var seen = set.empty()
  if flag { seen = seen.add("text") } else { seen = seen.add(1) }
}
