proc show(value) [io] { print $value }
proc forward(value) [io, error] { show(value)? }
forward(7)?
forward("ok")?
