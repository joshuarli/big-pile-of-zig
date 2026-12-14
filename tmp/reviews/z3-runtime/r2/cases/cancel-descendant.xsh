let h = spawn run /bin/sh -c "trap 'exit 0' TERM; (trap '' TERM; touch ready; sleep 0.5; touch survived) & while [ ! -f ready ]; do sleep 0.01; done; while :; do sleep 0.05; done" ?
time.sleep(130ms)
h.cancel(kill_after: 80ms)?
time.sleep(700ms)
print (p"survived".exists()?)
