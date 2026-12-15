let rows: List[ProcessEntry] = process.list()? |> collect
var spaced = 0
var unnamed = 0
var unordered = 0
var last = 0
for row in rows {
  if row.argv.starts_with(" ") { spaced += 1 }
  if row.argv0 == "" or row.argv == "" { unnamed += 1 }
  if row.pid <= last { unordered += 1 }
  last = row.pid
}
print (rows.len() > 0)
print "spaced=${spaced} unnamed=${unnamed} unordered=${unordered}"
pure first_pid(entries: List[ProcessEntry]) -> Int { entries[0].pid }
print (first_pid(rows) > 0)
