let child = spawn run /bin/sleep 2 ?
let started = time.now()
let result = within 100ms {
  let st = wait child?
  1
}
let elapsed = time.now() - started
print (result is Err(_)) "${elapsed < 1000}"
