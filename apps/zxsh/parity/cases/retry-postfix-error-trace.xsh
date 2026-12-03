error Fault = failed(message: Str)
pure attempt() -> Result[Int, Fault] {
  Err(Fault.failed(message: "stopped"))
}
pure complete() -> Result[Int, Fault] {
  let value = retry [] { attempt()? }?
  Ok(value + 1)
}

let value = complete()?
print $value
