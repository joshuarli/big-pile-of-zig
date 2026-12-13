env ({ZXSH_PATHS: ":/usr/bin::/opt/x y:", ZXSH_EMPTY: ""}) {
  for entry in env.path_list("ZXSH_PATHS")? { print (entry) "|" }
  for entry in env.path_list("ZXSH_EMPTY")? { print (entry) "|" }
  for name in ["ZXSH_MISSING", "", "A=B"] {
    if let Err(failure) = env.path_list(name) { print (failure.message) }
  }
}
env ({ZXSH_RAW: b"/one\xff:/two" as Path}) {
  let entries = env.path_list("ZXSH_RAW")?
  print (entries[0].bytes() == b"/one\xff")
  print (entries[1].bytes() == b"/two")
}
