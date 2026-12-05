proc f() -> Int {
  let r = fs.mkfifo(p"span-fixture", mode: 65536)
  let _ = r?
  return 1
}
print (f())
