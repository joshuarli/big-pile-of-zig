proc literal() [process, error] -> Str {
  return run.text printf "%s\n" when unless ?
}
print ${literal()}
