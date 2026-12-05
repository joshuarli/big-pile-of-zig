let rows = run.stream --text sh -c "printf 'a\\nb\\n'; exit 7"
for row in rows { print $row }
print "unreachable"
