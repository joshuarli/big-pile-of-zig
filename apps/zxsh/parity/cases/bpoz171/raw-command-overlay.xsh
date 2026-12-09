let result = run.text EXAMPLE=r"\501 $unset" sh -c "printf '%s' \"\$EXAMPLE\""
print $result
