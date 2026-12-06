# Storing an item of a list whose type is still inferred into a typed local
# fixes the item type.
proc scan(lines: List[Str]) [error] -> Unit {
  var ring = []
  var lineno = 0
  for line in lines {
    lineno += 1
    if line == "!" {
      var first = lineno
      if ! ring.is_empty() { first = ring[0] }
      print (first)
      ring = []
    } else {
      ring += [lineno]
    }
  }
}

scan(["a", "b", "!", "c", "!", "!"])
