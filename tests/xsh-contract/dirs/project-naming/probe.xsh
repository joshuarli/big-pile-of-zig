# Directory discovery reads the host process environment, not XSH's scoped
# overlay, so the probe launches a child XSH under an explicit environment.
let xsh = applet.current_exe()?
let home_root = fs.tempdir()?
let home = home_root.host_path()?
let script = p"inputs/child.xsh"
let body = "unset XDG_CACHE_HOME XDG_CONFIG_HOME XDG_DATA_HOME XDG_STATE_HOME XDG_RUNTIME_DIR; exec \"$1\" \"$2\""
env ({HOME: home}) {
  let observed = run.text sh -c $body sh $xsh $script ?
  p"effects/observed.txt".write(observed)
  print $observed
}
