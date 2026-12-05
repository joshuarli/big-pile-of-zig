let rows = run.stream --text sh -c "printf 'x\\r\\ny\\n\\nz'"
for row in rows { print "[$row]" }
