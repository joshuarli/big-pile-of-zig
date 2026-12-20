proc capture() [process, error] { run.capture --text sh -c "exit 4" }
proc checked() [process, error] { run.text sh -c "exit 4" }
capture()
assert checked() is Err(_)
print "done"
