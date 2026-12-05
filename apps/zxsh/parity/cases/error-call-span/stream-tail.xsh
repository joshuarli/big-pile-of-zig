proc f() -> Int {
  let rows = run.stream --text sh -c "echo row; exit 7"
  for row in rows { print $row }
  return 1
}
print (f())
