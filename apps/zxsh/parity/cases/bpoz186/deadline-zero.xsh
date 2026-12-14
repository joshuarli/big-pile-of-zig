let rows = run.stream --text --timeout=0ms /bin/sh -c "echo row"
for row in rows { print $row }
