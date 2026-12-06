defer { print "outer cleanup" }
defer {
  print "cleanup start"
  process.kill(process.current_pid()?, "TERM")?
  let start = time.now()
  time.sleep(200ms)
  let elapsed = time.now() - start
  print (elapsed >= 200)
  for i in [1, 2] { print $i }
  p"step2".write("x")?
  print "cleanup done"
}
print "body"
