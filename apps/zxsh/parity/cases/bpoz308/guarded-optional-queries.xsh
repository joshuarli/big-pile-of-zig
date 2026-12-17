proc main() {
  let absent: List[Int]? = null
  let present: Str? = ""
  let name: Str? = null
  let some: Str? = "xyz"
  print f"{absent?.is_empty() == null} {present?.is_empty() ?? false} {name?.starts_with("x") == null} {some?.starts_with("x") ?? false} {some?.ends_with("z") ?? false}"
}
