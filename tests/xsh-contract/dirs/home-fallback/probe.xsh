# An unset or empty HOME makes Rust's dirs-sys fall back to the passwd entry.
# The parent records the ambient home before it is removed from the child.
let passwd_home = env.Path.HOME?
let xsh = applet.current_exe()?
let home_root = fs.tempdir()?
let script = p"inputs/child.xsh"
let unset_body = "unset HOME XDG_CACHE_HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_RUNTIME_DIR; exec \"$1\" \"$2\""
let empty_body = "export HOME=\"\"; unset XDG_CACHE_HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_RUNTIME_DIR; exec \"$1\" \"$2\""

env ({XSH_DIRS_EXPECT_HOME: passwd_home, XSH_DIRS_CASE: "unset"}) {
  let observed = run.text sh -c $unset_body sh $xsh $script ?
  p"effects/unset.txt".write(observed)
  print $observed
}
env ({XSH_DIRS_EXPECT_HOME: passwd_home, XSH_DIRS_CASE: "empty"}) {
  let observed = run.text sh -c $empty_body sh $xsh $script ?
  p"effects/empty.txt".write(observed)
  print $observed
}
