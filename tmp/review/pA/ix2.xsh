pure f(items) {
  var copy = items
  copy[0] = 5
  copy
}
let m: Map[Int, Int] = {[0]: 1}
print ${f(m)[0]} ${m[0]}
