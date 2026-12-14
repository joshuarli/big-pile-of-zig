let rows = (run.stream --text /bin/sh -c "echo row")
for row in rows { print $row }
