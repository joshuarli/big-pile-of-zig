pure consume(value: Record) -> Int { let _ = value; 9 }
pure guarded(value, flag) -> Int { if flag != null { consume(value.inner) } else { 0 } }
print "before"
print ${guarded(7, null)}
