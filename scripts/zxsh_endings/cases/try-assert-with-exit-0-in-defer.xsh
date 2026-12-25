# 3 [after]
let r: Result[Int] = try { defer { exit 0 }; assert 1 == 2; 1 }
print "after"
run false
