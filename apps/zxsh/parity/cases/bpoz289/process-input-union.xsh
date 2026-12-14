proc prepare(input: Union[Bytes, Path] = b"", flag = false) [process, error] -> Result[Command, Error] {
  let words = [p"true"]
  if input is Path {
    Ok(process.command_argv(p"/bin/true", words, p".", {}, input, p"out", p"err"))
  } else {
    Ok(process.command_argv(p"/bin/true", words, p".", {}, input, p"out", p"err"))
  }
}
let _ = prepare()?
let _ = prepare(p"in")?
print "prepared"
