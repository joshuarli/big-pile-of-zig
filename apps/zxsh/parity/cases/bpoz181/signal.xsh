let rows = run.stream --text sh -c "echo a; kill -9 \$\$"
for row in rows { print $row }
print "unreachable"
