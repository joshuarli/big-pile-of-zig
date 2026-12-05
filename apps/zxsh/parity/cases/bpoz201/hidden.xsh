##! Private enum choices.
enum Choice { Same, HiddenOther }
## Return a private choice.
export pure choice() -> Choice { Same }
