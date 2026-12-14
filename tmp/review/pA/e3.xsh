pure f() {
  var m = map.empty()
  m["a"] = 1
  m
}
print ${f().get("a")?}
