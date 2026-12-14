let missing = p"/dev/null/not-a-directory".resolve()
if let Err(failure) = missing {
  print $failure.message
  print ${failure.errno ?? 0}
} else { assert false }
