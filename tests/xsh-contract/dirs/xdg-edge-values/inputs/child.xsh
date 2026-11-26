let home = env.Path.HOME?
let label = e"XSH_DIRS_CASE"?

match fs.project_root("cache", "dev", "LaputaSystems", "Probe App") {
  Ok(root) => {
    let rel = root.host_path()?.relative_to(home)
    let acceptable = rel == p"Library/Caches/dev.LaputaSystems.Probe-App" or
      rel == p".cache/probeapp" or
      (label == "absolute" and rel == p"xdg-cache/probeapp")
    if acceptable { print f"cache-{label} ok" } else { print f"cache-{label} unexpected" }
  }
  Err(_) => print f"cache-{label} unavailable"
}

match fs.project_root("runtime", "dev", "LaputaSystems", "Probe App") {
  Ok(root) => {
    let rel = root.host_path()?.relative_to(home)
    let acceptable = label == "absolute" and rel == p"xdg-runtime/probeapp"
    if acceptable { print f"runtime-{label} ok" } else { print f"runtime-{label} unexpected" }
  }
  Err(_) => {
    if label == "absolute" {
      # macOS has no runtime directory even with XDG_RUNTIME_DIR set.
      print "runtime-absolute ok"
    } else {
      print f"runtime-{label} unavailable"
    }
  }
}
