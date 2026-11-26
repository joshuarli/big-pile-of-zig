let xsh = applet.current_exe()?
let script = p"inputs/child.xsh"
let body = "TZ='EST5EDT,M3.2.0,M11.1.0' exec \"$1\" \"$2\""
let observed = run.text sh -c $body sh $xsh $script?
p"effects/timezone-dst.txt".write(observed)
io.write_stdout(observed)?
