# 3 [1|1|dld|hook|sd]
stream st(n: Int) [process, error, io, time] -> Stream[Int] { defer { run sleep 0.2; print "sd" }; for i in [1, 2, 3] { run sleep 0.25; yield i } }
stream dl(n: Int) [process, error, io, time] -> Stream[Int] { defer { print "dld" }; yield @st(n) }
on int [process, error, io, time, fs] { print "hook"; exit 0 }
on term [process, error, io, time, fs] { print "hook"; exit 5 }
run sh -c r"(sleep 0.4; kill -INT $PPID) >/dev/null 2>&1 &"
stream sx(n: Int) [process, error, io, time, fs] -> Stream[Int] { defer { for i in dl(1) { print $i }; print "xd" }; yield 1; yield 2 }
for i in sx(1) { print $i; break }
print "after"
