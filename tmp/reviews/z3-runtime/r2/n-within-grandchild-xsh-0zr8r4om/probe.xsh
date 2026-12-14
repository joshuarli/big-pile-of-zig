let result = within 150ms {
  run /bin/sh -c "trap 'exit 0' TERM; (trap '' TERM; sleep 0.5; touch survived) & while :; do :; done"
  1
}
time.sleep(700ms)
print (result is Err(_)) (p"survived".exists()?)
