proc captured_bytes() -> Result[Unit] {
  let _ = run.bytes false
  Ok()
}

proc text_record() -> Result[Unit] {
  let output = run.capture --text false
  print output.status.exited_with(1)
  Ok()
}

proc bytes_record() -> Result[Unit] {
  let output = run.capture --bytes false
  print output.status.exited_with(1)
  Ok()
}

print (captured_bytes() is Err(_))
print (text_record() is Ok(_))
print (bytes_record() is Ok(_))
