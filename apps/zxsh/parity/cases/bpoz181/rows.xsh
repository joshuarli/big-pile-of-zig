let rows = run.stream --text sh -c "printf row; exit 0" ?
for row in rows { print $row }
