proc list_failure(read: Result[List[Path]]) -> Str {
  if let Err(error) = read { return error.message }
  "ok"
}
proc text_failure(read: Result[Str]) -> Str {
  if let Err(error) = read { return error.message }
  "ok"
}
env ({XSH_TR_TEXT: "  keep  ", XSH_TR_DIR: "/tmp/xsh-typed", XSH_TR_LIST: "/a:/b", XSH_TR_GAPS: ":/x::", XSH_TR_EMPTY: ""}) {
  print f"[{env.Str.XSH_TR_TEXT?}]"
  print (env.Str.XSH_TR_MISSING ?? "fallback")
  let dir = env.Path.XSH_TR_DIR?
  print (dir == p"/tmp/xsh-typed")
  print (dir.name)
  print f"[{env.Path.XSH_TR_MISSING?}]"
  print f"[{env.Path.XSH_TR_EMPTY?}]"
  print (env.Path.XSH_TR_MISSING ?? p"/unused")
  let list = env.PathList.XSH_TR_LIST?
  print (list.len())
  for item in list { print f"<{item}>" }
  let gaps = env.PathList.XSH_TR_GAPS?
  print (gaps.len())
  for item in gaps { print f"<{item}>" }
  print (env.PathList.XSH_TR_EMPTY?.len())
  print ((env.PathList.XSH_TR_MISSING ?? [p"/fallback"]).len())
  let raw = b"/tmp/xsh-typed-\xff" as Path
  e"XSH_TR_RAW" = raw
  print (env.Path.XSH_TR_RAW? == raw)
  print (env.PathList.XSH_TR_RAW?[0] == raw)
  print (env.Str.XSH_TR_RAW ?? "not text")
  print ("typed" in env.Path.XSH_TR_DIR?)
  print (list_failure(env.PathList.XSH_TR_MISSING))
  print (text_failure(env.Str.XSH_TR_RAW))
}
proc reader() [env] -> Result[Path] { env.Path.XSH_TR_LATER }
env ({XSH_TR_LATER: "/later"}) {
  print (reader()?)
}
print (reader()?)
let first = env.PathList.PATH?
print (first.len() > 0)
