pure matches(pattern: Str, value: Str) -> Bool {
  regex.compile("^" + pattern + "$").matches(value)
}
print (matches("a", "a"))
print (matches("(", "a"))
