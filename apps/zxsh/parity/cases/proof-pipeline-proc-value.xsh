proc child() [io] -> Int { print "child"; 1 }
proc parent() [io] { [1] |> each { |_| let n = child(); print $n } }
parent()
