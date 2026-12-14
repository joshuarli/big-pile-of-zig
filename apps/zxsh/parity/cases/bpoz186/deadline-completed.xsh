let rows = run.stream --text --timeout=500ms /bin/sh -c "echo row"
time.sleep(550ms)
for row in rows { print $row }
