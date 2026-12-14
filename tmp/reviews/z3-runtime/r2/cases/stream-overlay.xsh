let rows = run.stream --text VALUE=underlay sh -c "printf '%s\\n' \"\$VALUE\"" ?
for row in rows { print $row }
