let rows = run.stream --text awk "BEGIN { s = sprintf(\"%65535s\", \"\"); while (1) print s }"
var n = 0
for row in rows { n = n + 1 }
print "unreachable $n"
