# 0 [j|j|2|p20|p22|p24|1|sqd|p14|p16]
stream sq(n: Int) [process, error, io, time, fs] -> Stream[Int] { errdefer { print "sqe" }; defer { print "sqd" }; for i in [1, 2] { yield i } }
proc f0() [process, error, io, time, fs] -> Result[Int, Error] { errdefer { print "p2" }; errdefer { let c4 = spawn run true ?; let _ = wait c4?; print "w4"; print "p6"; print "p8" }; exit 0 }
defer { defer { for z12 in sq(1) { print $z12; break }; print "p14"; print "p16" }; exit 0 }; defer { print "p20"; print "p22"; print "p24" }; cd (p"/tmp") { defer { let v27 = f0(); print (v27 is Ok(_)); print "p29"; let c31 = spawn run true ?; let _ = wait c31?; print "w31" }; let l33 = [1, 2] |> par-map(jobs: 2) { |n| defer { print "j" }; n } |> collect(); print (l33.len()) }
