proc f() -> Int {
  let rows = run.stream --text span-no-such-command ?
  for row in rows { print $row }
  return 1
}
print (f())
