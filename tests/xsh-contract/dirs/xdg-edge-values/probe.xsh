# XSH's directories crate reads the process environment. Each invocation uses
# a fresh child with one explicit XDG state: absent, empty, relative, absolute.
let xsh = applet.current_exe()?
let home_root = fs.tempdir()?
let home = home_root.host_path()?
let script = p"inputs/child.xsh"
let unset_body = "unset XDG_CACHE_HOME XDG_RUNTIME_DIR XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME; exec \"$1\" \"$2\""
let keep_body = "unset XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME; exec \"$1\" \"$2\""

env ({HOME: home, XSH_DIRS_CASE: "unset"}) {
  let observed = run.text sh -c $unset_body sh $xsh $script ?
  p"effects/unset.txt".write(observed)
  print $observed
}
env ({HOME: home, XSH_DIRS_CASE: "empty", XDG_CACHE_HOME: "", XDG_RUNTIME_DIR: ""}) {
  let observed = run.text sh -c $keep_body sh $xsh $script ?
  p"effects/empty.txt".write(observed)
  print $observed
}
env ({HOME: home, XSH_DIRS_CASE: "relative", XDG_CACHE_HOME: "relative/cache", XDG_RUNTIME_DIR: "relative/runtime"}) {
  let observed = run.text sh -c $keep_body sh $xsh $script ?
  p"effects/relative.txt".write(observed)
  print $observed
}
env ({HOME: home, XSH_DIRS_CASE: "absolute", XDG_CACHE_HOME: fp"{home}/xdg-cache", XDG_RUNTIME_DIR: fp"{home}/xdg-runtime"}) {
  let observed = run.text sh -c $keep_body sh $xsh $script ?
  p"effects/absolute.txt".write(observed)
  print $observed
}
