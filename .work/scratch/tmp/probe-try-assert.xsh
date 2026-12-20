let assertion: Result[Unit] = try { assert false }
print ${assertion is Err(_)}
