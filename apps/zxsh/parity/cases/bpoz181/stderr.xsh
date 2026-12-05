let rows = run.stream --text sh -c "echo out; echo err >&2"
for row in rows { print $row }
