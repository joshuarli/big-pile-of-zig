proc say(text: Str) {
  print $text
}

proc asked(text: Str) -> Bool {
  print $text
  true
}

say("when true") when true
say("when false") when false
say("unless true") unless true
say("unless false") unless false
say("payload") when asked("condition")
