let started = time.now()
let result = within 300ms {
  run sh -c "trap '' TERM; (sleep 1; touch survived) & wait"
  5
}
let elapsed = time.now() - started
assert elapsed >= 430 and elapsed < 3000
time.sleep(1s)
print (result is Err(_))
