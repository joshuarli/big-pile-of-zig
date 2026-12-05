let status = run.status ./missing < absent-input > absent-output
print (status.ok)
