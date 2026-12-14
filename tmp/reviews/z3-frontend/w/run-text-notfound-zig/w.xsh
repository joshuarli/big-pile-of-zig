let t = run.text definitely-not-a-cmd-xyz
match t { Ok(v) => print "ok"; Err(e) => print $e.message }
