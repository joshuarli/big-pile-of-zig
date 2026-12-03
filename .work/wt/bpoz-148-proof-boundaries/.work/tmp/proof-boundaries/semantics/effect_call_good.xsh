proc show(item: Int) [io] { print $item }
proc go() [io, error] { [1, 2] |> each { |item| show(item) } }
go()
