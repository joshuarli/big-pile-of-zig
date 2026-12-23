# 3 [b|hook|false|d]
stream st(n: Int) [process, error, io, time] -> Stream[Int] { defer { run sleep 0.2; print "sd" }; for i in [1, 2, 3] { run sleep 0.25; yield i } }
on term [process, error, io, time, fs] { print "hook"; exit 0 }
run sh -c r"(sleep 0.34; kill -TERM $PPID; sleep 0.05; kill -INT $PPID) >/dev/null 2>&1 &"
if [1].len() == 1 { defer { let t9: Result[Int] = try { let ll = st(1) |> collect(); print (ll.len()); 1 }; print (t9 is Ok(_)); print "d" }; print "b" }
print "after"
