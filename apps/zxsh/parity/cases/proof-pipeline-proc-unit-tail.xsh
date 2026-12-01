proc child() [io] { print "child" }
proc parent() [io, error] { [1] |> each { |_| child() } }
parent()
