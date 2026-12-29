let a = Err("x") ?? { |problem| problem + "!" }
print $a
