let captured = run.text /bin/sh -c "(sleep 0.35; touch later) & printf '%s' parent"
print $captured (p"later".exists()?)
time.sleep(500ms)
print (p"later".exists()?)
