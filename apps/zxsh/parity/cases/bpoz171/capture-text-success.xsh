let c = run.capture --text printf hi
print "[${c.stdout}][${c.stderr}] ${c.status.ok}"
