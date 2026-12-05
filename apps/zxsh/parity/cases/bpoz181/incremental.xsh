let rows = run.stream --text sh -c "echo one; i=0; while [ ! -e marker ] && [ \$i -lt 300 ]; do sleep 0.01; i=\$((i+1)); done; if [ -e marker ]; then echo two; else echo late; fi" ?
for row in rows {
  print $row
  if row == "one" { run touch marker }
}
