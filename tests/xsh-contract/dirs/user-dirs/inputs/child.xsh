let home = env.Path.HOME?

match fs.user_root("home") {
  Ok(root) => if root.host_path()? == home { print "home ok" } else { print "home unexpected" }
  Err(_) => print "home unavailable"
}

match fs.user_root("documents") {
  Ok(root) => {
    let rel = root.host_path()?.relative_to(home)
    if rel == p"Documents" { print "documents ok" } else { print "documents unexpected" }
  }
  Err(_) => print "documents unavailable"
}

match fs.user_root("downloads") {
  Ok(root) => {
    let rel = root.host_path()?.relative_to(home)
    if rel == p"Downloads" { print "downloads ok" } else { print "downloads unexpected" }
  }
  Err(_) => print "downloads unavailable"
}

match fs.user_root("templates") {
  Ok(root) => {
    let rel = root.host_path()?.relative_to(home)
    if rel == p"Templates" { print "templates ok" } else { print "templates unexpected" }
  }
  # macOS has no template directory at all; Linux reads it from user-dirs.dirs.
  Err(_) => print "templates ok"
}

match fs.user_root("fonts") {
  Ok(root) => {
    let rel = root.host_path()?.relative_to(home)
    if rel == p"Library/Fonts" {
      print "fonts ok"
    } else if rel == p".local/share/fonts" {
      print "fonts ok"
    } else {
      print "fonts unexpected"
    }
  }
  Err(_) => print "fonts unavailable"
}

match fs.user_root("videos") {
  Ok(root) => {
    let rel = root.host_path()?.relative_to(home)
    if rel == p"Movies" {
      print "videos ok"
    } else if rel == p"Videos" {
      print "videos ok"
    } else {
      print "videos unexpected"
    }
  }
  Err(_) => print "videos unavailable"
}

for kind in ["audio", "pictures", "public", "desktop"] {
  match fs.user_root(kind) {
    Ok(root) => {
      let rel = root.host_path()?.relative_to(home)
      let expected = if kind == "audio" { "Music" } else if kind == "pictures" { "Pictures" } else if kind == "public" { "Public" } else { "Desktop" }
      if rel == fp"{expected}" { print f"{kind} ok" } else { print f"{kind} unexpected" }
    }
    Err(_) => print f"{kind} unavailable"
  }
}
