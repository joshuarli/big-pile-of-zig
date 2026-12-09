## A choice.
export type Choice =
  Selected(Int) # selected
  | Wrapped(List[Str])
  | Empty # absent
## Same nominal identity.
export type Alias = Choice
print "after"
