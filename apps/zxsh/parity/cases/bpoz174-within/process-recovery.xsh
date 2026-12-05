let result = within 2s {
  let inner = try { run sh -c "exit 17" }
  match inner {
    Ok(_) => "swallowed"
    Err(failure) => failure.message
  }
}
print (result ?? "timeout")
