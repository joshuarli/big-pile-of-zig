proc typed_preload(value: Str?) [env, error] -> Result[Str, Error] {
  if value == null { "absent" } else {
    env ({SCOPE_TAIL: value}) { env.get("SCOPE_TAIL")? }?
  }
}

proc preload(value) [env, error] -> Result[Str, Error] {
  if value == null { "absent" } else {
    env ({SCOPE_TAIL: value, SCOPE_OTHER: "z"}) { env.get("SCOPE_TAIL")? }?
  }
}

proc verify() [env, error, io] -> Result[Unit] {
  let present: Str? = "kept"
  print ${typed_preload("plain")?}
  print ${typed_preload(present)?}
  print ${typed_preload(null)?}
  print ${preload("plain")?}
  print ${preload(present)?}
  print ${preload(null)?}
  print ${preload(p"/a/b")?}
  print ${preload([p"/a", p"/b"])?}
  print ${env.get_or("SCOPE_TAIL", "unset")?}
  print ${env.get_or("SCOPE_OTHER", "unset")?}
}

verify()?
