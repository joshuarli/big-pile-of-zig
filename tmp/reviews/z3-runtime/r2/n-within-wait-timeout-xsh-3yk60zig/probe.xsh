let child = spawn run /bin/sleep 2 ?
let started = time.now()
let result = within 100ms {
  let completed = process.wait_timeout([child], 5s)?
  completed == null
}
let elapsed = time.now() - started
print (result is Err(_)) "${elapsed < 1000}"
