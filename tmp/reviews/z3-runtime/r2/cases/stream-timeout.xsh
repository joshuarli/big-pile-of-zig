let rows = run.stream --text --timeout=40ms sh -c "sleep 0.25; echo marker" ?
for row in rows { print $row }
