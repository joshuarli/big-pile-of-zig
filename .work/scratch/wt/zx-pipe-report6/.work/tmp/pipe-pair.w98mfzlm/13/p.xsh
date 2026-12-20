let late = try { run false | run cat > result }
if let Err(e) = late { print $e.message }
