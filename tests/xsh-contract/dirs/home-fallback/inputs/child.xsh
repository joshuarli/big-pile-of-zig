let expected = e"XSH_DIRS_EXPECT_HOME"?
let label = e"XSH_DIRS_CASE"?

match fs.user_root("home") {
  Ok(root) => {
    if root.host_path()? == fp"{expected}" {
      print f"home-{label} ok"
    } else {
      print f"home-{label} unexpected"
    }
  }
  Err(_) => print f"home-{label} unavailable"
}
