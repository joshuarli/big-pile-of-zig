pure guard_pick() -> Int { guard false else { return 2 } }
pure branch_pick() -> Int { if false {} else { return 3 } }
pure unless_pick() -> Int { return 4 unless false }
print ${guard_pick()} ${branch_pick()} ${unless_pick()}
