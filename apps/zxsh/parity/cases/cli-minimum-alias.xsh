cli main(max_count: Int) with {parameters: {max_count: {form: "-j --limit N", min: 1}}} { print $max_count }
