# A name without its NUL, a non-hex size field, a header cut short and a
# non-newc magic are refused while the stream is read, not when it is opened.
# Each fixture therefore runs in a child, whose exit status is observable.
let xsh = applet.current_exe()?
let child = p"inputs/list-child.xsh"
for name in ["no-nul", "bad-size", "truncated", "bad-magic"] {
  env ({CPIO_FIXTURE: name}) {
    let captured = run.capture --text $xsh $child
    print f"{name} {captured.status.exited_with(0)}"
  }
}
