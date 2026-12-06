proc invoke(value, action: Proc) { let observed = action.call(); value }
