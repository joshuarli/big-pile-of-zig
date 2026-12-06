# Origin: Rust XSH 2c92eebef tests/xsh/checker-boundaries.xsh
# test_checker_reports_the_conflicting_standard_record_name_once: a declared
# type may not reuse a built-in or standard record name, and the conflict is
# reported once.
type Group = {name: Str, size: Int}
type NetResponse = {status: Int}
type Path = {raw: Str}
pure label(member: Group) -> Str { member.name }
let member = Group(name: "a", size: 1)
print (label(member))
