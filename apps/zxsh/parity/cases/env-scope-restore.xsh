proc show(tag: Str) [env, error, io] {
  print $tag ${env.get("PATH")?}
}

proc nested() [env, error, io] -> Result[Unit] {
  env ({PATH: "/outer"}) {
    defer show("outer-defer")
    env ({PATH: [p"/c", p"/d"]}) {
      defer show("inner-defer")
      return
    }
  }
}

proc early(value: Str) -> Int {
  env ({PATH: value}) {
    return 3
  }?
  4
}

env ({PATH: "/base"}) {
  nested()?
  show("restored")
  print ${early("/ret")}
  for i in [1, 2, 3] {
    env ({PATH: f"/loop{i}"}) {
      continue when i == 1
      show("loop")
      break
    }?
  }
  env.PATH.prepend(p"/first")?
  env ({PATH: "/shadow"}) {
    env.PATH.append(p"/last")?
    show("changed")
  }?
  show("kept")
  let failed: Result[Unit] = try {
    env ({PATH: "/fail"}) {
      defer show("fail-defer")
      assert false, "boom"
    }?
  }
  match failed {
    Ok(_) => print "ok"
    Err(error) => print $error.message
  }
  show("after")
}?

env ({PATH: "/fatal"}) {
  defer show("cleanup")
  let bad = [1][5]
}?
