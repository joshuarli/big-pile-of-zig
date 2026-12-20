let input = try run.status true <&0
let output = try run.status true >&2
if let Err(e) = input { print $e.kind }
if let Err(e) = output { print $e.kind }
