let rows = run.stream --text BPOZ186=child /bin/sh -c "echo \"\$BPOZ186\""
for row in rows { print $row }
