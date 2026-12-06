let result = within 500ms {
  let rows = run.stream --text sh -c "trap '' TERM; (until [ -e go ]; do sleep 0.01; done; touch survived) >/dev/null 2>&1 & touch ready; while :; do :; done" ?
  var count = 0
  for row in rows { count += 1 }
  count
}
p"go".write("")?
time.sleep(400ms)
print (result is Err(_)) (p"survived".exists()?)
