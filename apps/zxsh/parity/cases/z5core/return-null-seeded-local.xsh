pure parent(target: Str, child: Str) -> Str? {
  var previous = null
  for component in target.split("/") {
    return previous when component == child
    previous = component
  }
  null
}
print (parent("a/b/c", "c") ?? "none")
print (parent("a/b/c", "a") ?? "none")
print (parent("a/b/c", "z") ?? "none")
