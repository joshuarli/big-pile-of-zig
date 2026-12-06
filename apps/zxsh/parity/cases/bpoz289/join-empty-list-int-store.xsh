proc f() [error] -> Unit {
  var words = []
  print (words.join(","))
  words += [1]
}

f()
