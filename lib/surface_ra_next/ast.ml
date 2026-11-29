type t = Name of string | Call of { name : string; arguments : argument list }
and argument = { label : string option; value : t }
