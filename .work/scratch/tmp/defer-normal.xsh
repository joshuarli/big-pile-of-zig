proc f() [error] { defer { error.fail("inner")? }
 print "body" }
f()
