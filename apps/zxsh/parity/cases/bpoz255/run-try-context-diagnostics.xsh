proc status_tail() [process] -> Unit { run.status false ? }
proc status_bound() [process] -> Unit { let s = run.status false ?
print "bound" }
proc status_result() [process] -> Result[Unit] { run.status false ?
return Ok() }
proc text_tail() [process] -> Unit { run.text echo hi ? }
proc text_bare() [process] -> Unit { run.text echo hi
print "after" }
proc text_bound() [process] -> Result[Unit] { let t = run.text echo hi ?
return Ok() }
