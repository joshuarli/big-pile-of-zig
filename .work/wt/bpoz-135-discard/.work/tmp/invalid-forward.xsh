proc announce(value) [io] { print $value }
proc forward(value) [io, error] { announce(value)? }
forward([1, 2])?
