let c = run.capture --text --accept=[1] sh -c "printf o; exit 1"
print "[${c.stdout}] ${c.status.ok}"
