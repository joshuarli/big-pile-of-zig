let fine = sqlite.memory(busy_timeout: 2147483647ms)?
print "maximum accepted"
fine.close()
let _ = sqlite.open(p"never.sqlite", busy_timeout: 2147483648ms)?
