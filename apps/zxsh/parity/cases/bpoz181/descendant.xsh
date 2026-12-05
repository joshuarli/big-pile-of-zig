let rows = run.stream --text sh -c "echo a; (sleep 0.5; echo b) &"
for row in rows { print $row }
print "done"
