let rows = run.stream --text sh -c "echo a; echo b"
for row in rows { print $row }
for row in rows { print "again $row" }
print "done"
