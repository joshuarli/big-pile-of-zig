let parent = p"/dev".resolve()?
let direct = p"/dev/null".resolve()?
assert p"/dev/../dev/null".resolve()? == direct
assert direct.parent() == parent
let missing = p"/dev/null/not-a-directory".resolve()
if let Err(failure) = missing {
  print $failure.message
  print ${failure.errno ?? 0}
} else { assert false }
