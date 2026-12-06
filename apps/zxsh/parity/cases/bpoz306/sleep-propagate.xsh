time.sleep(1ms)?
print "top"

proc pause() [time, error] {
  time.sleep(1ms)?
  print "in proc"
}

pause()?
var n = 0
while n < 2 {
  time.sleep(1ms)?
  n = n + 1
}
print f"looped {n}"
let ready = fp"{args[0]}"
print "unreachable"
