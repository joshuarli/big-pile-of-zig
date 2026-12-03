proc child() [io] { print "child" }
proc parent() [io] { [1] |> each { |_| child() } }
parent()
