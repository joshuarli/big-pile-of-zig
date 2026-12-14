let rows = run.stream --text --timeout=0ms /bin/sh -c "touch ran"
for row in rows { print $row }
