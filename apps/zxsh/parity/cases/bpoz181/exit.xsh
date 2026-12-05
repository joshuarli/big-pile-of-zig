let rows = run.stream --text sh -c "printf row; exit 7" ?
for row in rows { print $row }
