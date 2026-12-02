proc emit(value: Str) [io] -> Result[Unit] { print $value }
proc show(value: Str) -> Result[Unit] { emit(value) }
proc apply(callback, value) { callback(value); 8 }
proc policy() [io, error] -> Result[Int] { apply(show, "hello")? }
proc ignore(value: Str) [] -> Result[Unit] { let _ = value }
proc remain() [error] -> Result[Int] { apply(ignore, "hidden")? }
print policy()?
print remain()?
proc signal() [io] { print "implicit result" }
proc run_signal(callback) { callback(); 3 }
assert run_signal(signal)? == 3
