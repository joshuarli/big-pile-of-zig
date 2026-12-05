let entries = env.entries()?
print (entries.len() > 0)
var previous = ""
var ordered = true
for entry in entries {
  let name = entry.name.utf8()?
  if name < previous { ordered = false }
  previous = name
  if entry.name == bytes.from_text("LC_ALL") { print (entry.value.utf8()?) }
}
print (ordered)
print (applet.current_exe()?.exists()?)
