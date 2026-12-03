proc subject() [io] -> Result[Int] { print "subject"; Ok(1) }
proc label(text: Str) [io] -> Str { print $text; text }
let selected = match subject() { Err(_) => label("wrong"), Ok(_) => label("right") }
print $selected
proc rejected() [io] -> Result[Int, Str] { print "rejected"; Err("reason") }
let rejected_label = match rejected() { Ok(_) => label("wrong"), Err(reason) => label(reason) }
print $rejected_label
