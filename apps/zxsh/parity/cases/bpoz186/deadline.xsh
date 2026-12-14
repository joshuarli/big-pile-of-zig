let rows = run.stream --text --timeout=2s /bin/sh -c "printf 'ok\\n'"
for row in rows { print $row }
