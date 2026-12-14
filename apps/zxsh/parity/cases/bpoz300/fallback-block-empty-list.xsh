proc scan() [error] -> Result[List[Int], Str] {
  Err("missing")
}
let found = scan() ?? { |failure|
  []
}
print found.len()
