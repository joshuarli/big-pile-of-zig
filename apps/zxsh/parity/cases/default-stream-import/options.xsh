##! Producer defaults.
## Yields the requested item.
export stream rows(item = 4) [] -> Stream[Int] { yield item }
