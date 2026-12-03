proc show(item: Int) [io] { print $item }
proc go() [io] { for item in [1, 2] { show(item) } }
go()
