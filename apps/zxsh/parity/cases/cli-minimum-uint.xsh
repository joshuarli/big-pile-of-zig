cli main(count: UInt, numbers: List[UInt] = []) with {parameters: {count: {min: 1}, numbers: {form: "--number N", min: 2}}} { print $count }
