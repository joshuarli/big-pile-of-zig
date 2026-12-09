for count in [0, -1, 9223372036854775807] {
  match io.stdin_read(count) {
    Err(failure) => print (failure.message)
    Ok(_) => print "unexpected"
  }
}
print "done"
