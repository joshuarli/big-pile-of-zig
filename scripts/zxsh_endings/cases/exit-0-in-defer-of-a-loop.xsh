# 0 [1|p17|p19|sqd|w23|w25]
stream sq(n: Int) [process, error, io, time, fs] -> Stream[Int] { errdefer { print "sqe" }; defer { print "sqd" }; for i in [1, 2] { yield i } }
for i7 in [1, 2] { defer { defer { for z9 in sq(1) { print $z9; break } }; errdefer { let s11 = run.status false; print (s11.ok); print "p13"; exit 9 }; print "p17"; print "p19"; exit 0 }; let c23 = spawn run true ?; let _ = wait c23?; print "w23"; let c25 = spawn run true ?; let _ = wait c25?; print "w25" }
