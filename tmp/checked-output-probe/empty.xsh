match io.flush_stdout() {
  Err(_) => { exit 41 }
  Ok(_) => { exit 0 }
}
