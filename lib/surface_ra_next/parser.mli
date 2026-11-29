(** Parser for the redesigned relational-algebra language.

    Built on [angstrom]. A query is an expression: a value, or a comparison of
    two values, optionally followed by pipeline stages.

    - A value is a bare name, a qualified name, a literal or a call.
    - A name is a letter followed by any number of letters, digits and
      underscores. A qualified name is two names joined by a dot, as in
      [users.id]. The reserved words [and], [or], [not], [true] and [false]
      can't be names, though a longer name can start with one, as [android]
      does.
    - A literal is an int64, with an optional leading minus sign, [true] or
      [false], or a double-quoted string. The only escapes in a string are a
      backslash before a double quote or before another backslash.
    - A comparison is two values joined by [=], [<>], [<], [<=], [>] or [>=].
      Comparisons don't chain, so [1 < id < 3] is an error.
    - A call is a name followed directly by a parenthesised, comma-separated
      list of arguments, as in [cross(users, orders)]. A space between the name
      and the parenthesis is an error, as is a trailing comma. The list may be
      empty.
    - An argument is an expression, optionally preceded by a label: a name
      followed directly by a colon, as in [on: matches].
    - A stage is [|] followed by a call. The pipe passes the value on its left
      as the call's first argument, so [a | f(b)] parses exactly as [f(a, b)].
      No pipe node appears in the AST.

    Whitespace around the input, and around arguments, commas and pipes, is
    ignored. The parser doesn't know which functions exist; {!Lower} checks
    that. *)

type error = string
(** A parse error message, as produced by angstrom. *)

val parse : string -> (Ast.t, error) result
(** [parse input] parses [input] as a complete query. The whole input must be
    consumed, so trailing text is an error, as is empty input. *)
