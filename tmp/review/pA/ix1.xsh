pure f(items) {
  var copy = items
  copy[0] = 5
  copy
}
let orig = [1, 2]
let changed = f(orig)
print ${orig[0]} ${changed[0]}
