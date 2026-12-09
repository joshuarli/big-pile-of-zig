env ({ZXSH_LIST_A: "alpha", ZXSH_LIST_B: "", ZXSH_PATHS: ":/usr/bin::/opt/x y:", ZXSH_ONE: "/bin", ZXSH_EMPTY: ""}) {
  for entry in env.list()? {
    if entry.name.starts_with("ZXSH_") { print (entry.name) "=" (entry.value) }
  }
  print (env.path("ZXSH_ONE")?)
  print (env.path("ZXSH_MISSING")?) "|"
  print (env.path("ZXSH_MISSING", p"/fallback")?)
  print (env.path("ZXSH_EMPTY")?) "|"
  print (env.path("ZXSH_ONE", p"/ignored")?)
  for entry in env.path_entries("ZXSH_PATHS")? {
    print (entry.index) (entry.raw) "|" (entry.path) (entry.empty)
  }
  for entry in env.path_entries("ZXSH_EMPTY")? {
    print (entry.index) (entry.raw) "|" (entry.path) (entry.empty)
  }
  for entry in env.path_entries("ZXSH_ONE")? { print (entry.path) }
  for name in ["ZXSH_MISSING", "", "A=B"] {
    if let Err(failure) = env.path_entries(name) { print (failure.message) }
    if let Err(failure) = env.path(name) { print (failure.message) }
  }
}
