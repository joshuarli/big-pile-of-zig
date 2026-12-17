error Pull = Late

proc failed() -> Result[Int, Error] {
  let out = run.text sh -c "exit 4"
  Ok(out.byte_len())
}

proc custom() -> Result[Int, Error] {
  Err(Pull.Late("late"))
}

let nonzero = failed() is Err(ProcessError.NonzeroExit {..})
let other = failed() is Err(Pull.Late)
let late = custom() is Err(Pull.Late)
print $nonzero
print $other
print $late
