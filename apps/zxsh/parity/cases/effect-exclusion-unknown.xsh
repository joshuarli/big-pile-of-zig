print "before"
proc p(callback: Proc) [] -> Int { let _ = callback.call(); 42 }
