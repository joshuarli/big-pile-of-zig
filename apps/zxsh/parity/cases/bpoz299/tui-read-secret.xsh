let executable = applet.current_exe()?
let source = process.script_path()?
if args.is_empty() {
  tempdir work {
    let input = fp"{work}/input"
    input.write(b"alpha\r\r\nbeta\xff\n")?
    let output = run.text $executable $source -- child < $input ?
    print (output)
  }
} else {
  let first = tui.read_secret("First: ")?
  let second = tui.read_secret(prompt: "Second: ")?
  let eof = tui.read_secret("EOF: ")?
  print f"<{first}> <{second}> <{eof}>"
}
