proc prepare(input: Union[Bytes, Path]) [process] -> Command {
  process.command_argv(p"/bin/true", [p"true"], p".", {}, input, p"out", p"err")
}
let _ = prepare(b"")
print "prepared"
