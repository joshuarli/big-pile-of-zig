let rows = run.stream --text sh -c "printf 'a\\n\\377\\nc\\n'"
for row in rows { print $row }
print "unreachable"
