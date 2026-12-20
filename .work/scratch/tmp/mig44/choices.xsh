##! Nominal choices.
## A choice.
export enum Choice {
  Selected(Int) # selected café
  , Empty } # absent
## Same nominal identity.
export type Alias = Choice
