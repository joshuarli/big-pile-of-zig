let rows = run.stream --text sh -c "echo a; echo b; sleep 0.3; touch marker; echo c"
for row in rows {
  print $row
  break
}
run sleep 1
print "after"
