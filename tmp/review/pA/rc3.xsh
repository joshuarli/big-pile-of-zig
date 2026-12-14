error Failure = Bad
pure integer(failed: Bool) { if failed { Err(Failure.Bad()) } else { 7 } }
print ${integer(false) ?? 1}
