let rows = try run.stream --text /bin/sh -c "echo one; exit 2"
assert rows is Ok(_)
for row in rows { print $row }
