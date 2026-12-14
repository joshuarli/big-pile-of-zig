proc f() [error, process] { defer { error.fail("inner")? }
 exit 5 }
f()
