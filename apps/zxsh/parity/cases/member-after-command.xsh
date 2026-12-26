# A command ends with its line, so a `.name` below it is not a member of its last word.
let words: Map[Str] = {a: "b"}
words
  .len()
words
  # a note
  .len()
print $words.len()
  # a note
  .missing
let said = run.text echo hi
  .trim()
let again = run.text echo hi ?
  # a note
  .trim()
print ${words
  # inside brackets the line goes on
  .len()}
