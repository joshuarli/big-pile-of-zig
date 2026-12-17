proc main() {
  var stack = []
  var depth = 0
  var index = 0
  for item in [10, 20, 30] {
    if depth < stack.len() { stack[depth] = index } else { stack += [index] }
    depth += 1
    index += 1
  }
  print f"{stack[0]} {stack[1]} {stack[2]}"
}
