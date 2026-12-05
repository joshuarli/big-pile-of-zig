let value = "expanded"
let text = run.text printf "<%s>\n" r"\501 $value ${value}" r"" r"\" plainr"$value" "a"r"\501" r"\501""b" r"\501"tail x=r"\501" r"""line 1
line 2\501""" ${value}r"\501"
print $text
