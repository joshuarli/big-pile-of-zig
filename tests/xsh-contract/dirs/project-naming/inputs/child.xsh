let home = env.Path.HOME?

match fs.project_root("cache", "dev", "LaputaSystems", "Probe App") {
  Ok(root) => {
    let rel = root.host_path()?.relative_to(home)
    if rel == p"Library/Caches/dev.LaputaSystems.Probe-App" {
      print "cache ok"
    } else if rel == p".cache/probeapp" {
      print "cache ok"
    } else {
      print "cache unexpected"
    }
  }
  Err(_) => print "cache unavailable"
}

match fs.project_root("config", "", "", "Probe App") {
  Ok(root) => {
    let rel = root.host_path()?.relative_to(home)
    if rel == p"Library/Application Support/Probe-App" {
      print "config ok"
    } else if rel == p".config/probeapp" {
      print "config ok"
    } else {
      print "config unexpected"
    }
  }
  Err(_) => print "config unavailable"
}

match fs.project_root("data", "dev", "Laputa Systems", "Probe App") {
  Ok(root) => {
    let rel = root.host_path()?.relative_to(home)
    if rel == p"Library/Application Support/dev.Laputa-Systems.Probe-App" {
      print "data ok"
    } else if rel == p".local/share/probeapp" {
      print "data ok"
    } else {
      print "data unexpected"
    }
  }
  Err(_) => print "data unavailable"
}

match fs.project_root("state", "dev", "", "Probe App") {
  Ok(root) => {
    let rel = root.host_path()?.relative_to(home)
    if rel == p".local/state/probeapp" {
      print "state ok"
    } else {
      print "state unexpected"
    }
  }
  # macOS has no state directory; Linux falls back to XDG_STATE_HOME.
  Err(_) => print "state ok"
}

match fs.project_root("runtime", "dev", "", "Probe App") {
  Ok(root) => {
    let rel = root.host_path()?.relative_to(home)
    if rel == p".local/share/probeapp" {
      print "runtime ok"
    } else {
      print "runtime unexpected"
    }
  }
  Err(_) => print "runtime unavailable"
}
