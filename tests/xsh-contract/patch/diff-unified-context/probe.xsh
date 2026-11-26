let d = diff.unified(fp"inputs/original.txt", fp"inputs/modified.txt", context: 1)?
fp"effects/observed.txt".write(f"files={d.files}\nhunks={d.hunks}\n{d.text}")
print $d.files
print $d.hunks
print $d.text
