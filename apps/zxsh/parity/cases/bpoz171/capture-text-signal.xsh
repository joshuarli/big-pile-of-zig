let c = run.capture --text sh -c "printf o; kill -9 $$"
print "[${c.stdout}] ${c.status.ok} ${c.status.signaled()}"
