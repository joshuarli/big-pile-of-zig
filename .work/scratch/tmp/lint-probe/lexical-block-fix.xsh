proc mark(message: Str) [] { print $message }

var selected = 0
{
  # Keep the scope rationale.
  let local = 7
  defer mark("cleanup")
  selected = local
}
print $selected
