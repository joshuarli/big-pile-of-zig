from pathlib import Path
p=Path('apps/zxsh/README.md')
s=p.read_text()
def replace(old,new):
 global s
 assert s.count(old)==1
 s=s.replace(old,new)
replace('A two-arm Result match expression evaluates its subject once', 'A literal-pattern match evaluates its subject once and uses the first\n  matching arm. An integer match used as a value requires an `else` arm.\n  An incomplete statement match can finish without taking an arm.\n  A two-arm Result match expression evaluates its subject once')
replace('A `map .field` stage projects a record field.', '''A callback with an implicit item can use `.` for the item or
`.field` for a projection. A nested stage or Result fallback block has
its own item. For example, `rows |> where .size > 0 |> map .name`
returns the names of rows with a positive size. Inside a pure callable,
a callback can append to its own local list. Assigning to an enclosing
variable from that callback is rejected.''')
replace('A List can use `take(Int)` before or\nafter the callback stage.', '''A List can use `take(Int)` before or
after the callback stage. A List pipeline can end in `count()`.
A filtered comprehension such as `[row.name for row in rows if row.active]`
evaluates the filter before the projection for each item.''')
p.write_text(s)
