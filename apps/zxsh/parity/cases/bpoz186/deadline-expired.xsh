let rows = run.stream --text --timeout=100ms /bin/sh -c "sleep 5; touch late"
for row in rows { print $row }
