proc require_name(kind, name: Str) [io, process] {
  if name == "" { eprint f"missing name for {kind}"; exit 2 }
  print f"{kind}: {name}"
}
require_name("user", "root")
require_name(7, "")
