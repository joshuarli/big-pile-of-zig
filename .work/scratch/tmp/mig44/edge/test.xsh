proc stop() { abort(4) }
proc call() [] { stop() }
call()
