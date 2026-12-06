# `join` on a list whose items are not yet known makes them Str.
proc f() [error] -> Unit {
  let words = []
  print (words.join(" ") + "|")
  var more = []
  print (more.join(",") + "|")
  more += ["a", "b"]
  print (more.join(","))
}

f()
