# 0 [c|b|d]
defer { print "d" }
if true { defer { print "b" }
 cd (p"/tmp") { defer { print "c" }
 exit 0 } }
print "x"
