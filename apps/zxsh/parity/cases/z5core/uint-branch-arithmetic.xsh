let size: UInt = 1000
let read_only = size > 5000
for operation in ["--getro", "--getsz", "--getbsz"] {
  let value: UInt = if operation == "--getbsz" { 4096 } else if operation == "--getro" { if read_only { 1 } else { 0 } } else { size / 512 }
  print "$operation $value"
}
let grown: UInt = if read_only { 1 } else { size + 24 }
print $grown
let under: UInt = if read_only { 1 } else { size - 2000 }
print $under
