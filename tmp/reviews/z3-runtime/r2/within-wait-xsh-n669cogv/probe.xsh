let child = spawn run sh -c "sleep 1; exit 17" ?
let result = within 50ms {
  let completed = process.wait_timeout([child], 2s)?
  completed == null
}
print (result is Err(_))
match process.wait_timeout([child], 0ms) {
  Err(failure) => print $failure.message
  Ok(_) => print "child still live"
}
