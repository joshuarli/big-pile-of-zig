let rows = run.stream --text --timeout=0ms bpoz186-no-such-program
for row in rows { print $row }
