let h = spawn run --timeout=1ms /bin/sh -c "printf ready > ready.tmp && mv ready.tmp ready; exec sleep 10" ?
while ! p"ready".exists()? {
  time.sleep(1ms)
}
let result = wait h
test.error_kind(result, "timeout")
if let Err(error) = result {
  print $error.message
}
