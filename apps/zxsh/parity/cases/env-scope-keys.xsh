proc show(tag: Str) [env, error, io] {
  let first = env.get_or("SCOPE_ONE", "unset")?
  let second = env.get_or("SCOPE_TWO", "unset")?
  print $tag $first $second
}

proc inner(value: Str) [env, error, io] -> Result[Unit] {
  env ({SCOPE_ONE: value, SCOPE_TWO: [p"/x", p"/y"]}) {
    defer show("inner-defer")
    show("inner")
    return
  }
}

show("before")
env ({SCOPE_ONE: "a"}) {
  show("one")
  env ({SCOPE_TWO: p"/p", SCOPE_ONE: "b"}) {
    show("both")
  }?
  show("restored-one")
  inner("c")?
  show("after-inner")
}?
env ({}) {
  show("empty")
}?
show("after")
