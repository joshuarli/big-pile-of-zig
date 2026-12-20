let text = p"utf8".read_text()?
for hit in rx"(?u)\w+".find(text) { print "word" (hit.start) (hit.end) }
for hit in rx"(?u)\d+".find(text) { print "digit" (hit.start) (hit.end) }
for hit in rx"(?u)\s+".find(text) { print "space" (hit.start) (hit.end) }
for hit in rx"(?u)\b".find(text) { print "boundary" (hit.start) (hit.end) }
