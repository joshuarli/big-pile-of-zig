defer { print "outer" }
defer { exit 7 }
defer { print "inner" }
print "body"
