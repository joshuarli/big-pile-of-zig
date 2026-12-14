let _ = spawn run /bin/sh -c "sleep 0.18; touch side-effect" ?
time.sleep(350ms)
print (p"side-effect".exists()?)
