var after = false
let result = within 30ms {
  let inner = try { run sleep 2 }
  after = true
  inner is Ok(_)
}
print $after
print (result is Err(_))
