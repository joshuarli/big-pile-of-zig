io.write_stdout("hello")?
match io.flush_stdout() {
  Err(failure) => {
    eprint f"errno={failure.errno ?? -1} message={failure.message}"
    exit 41
  }
  Ok(_) => { exit 0 }
}
