let rows = run.stream --text --timeout=75ms /bin/sh -c "sleep 0.3; touch late"
time.sleep(600ms)
for row in rows { print $row }
