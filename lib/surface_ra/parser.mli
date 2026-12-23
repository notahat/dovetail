(** Parser for the relational-algebra language.

    Built on [angstrom]. A query is an expression: a boolean expression or a
    call without parentheses, optionally followed by pipeline stages.

    - A value is a bare name, a qualified name, a literal, a row, a relation, a
      type, a call, or an expression in parentheses. The parentheses only group,
      so they leave no node in the AST.
    - A name is a letter followed by any number of letters, digits and
      underscores. A qualified name is two names joined by a dot, as in
      [users.id]. The reserved words [and], [or], [not], [in], [as], [let],
      [true], [false], [none] and the type names [int64], [string], [bool] and
      [uuid] can't be names, though a longer name can start with one, as
      [android] does. [let] is reserved for later and has no meaning yet. Type
      names are reserved so a type can be told from a value: [{id: int64}] is a
      row type and [{id: 1}] a row. So each new scalar type, such as [date],
      becomes a reserved word and breaks any attribute or table already using
      that name.
    - A literal is an int64, with an optional leading minus sign, a UUID,
      [true], [false], [none], or a double-quoted string. A UUID is 8, 4, 4, 4
      and 12 hex digits joined by hyphens, in either case and without quotes, as
      in [0198c2f1-7a3b-7c1d-9e2f-4a5b6c7d8e9f]. It has no quotes because a
      quoted one would be a string, and turning strings into UUIDs where one is
      expected would be an implicit conversion. A tag, as in [uuid "..."], would
      repeat in every row of a result, since results print as valid input.
      Nothing else has a UUID's shape, as a name can't hold a hyphen and there
      is no subtraction. If RA gets subtraction, the whole shape should still
      read as a UUID. Anything else that starts with 8 hex digits and a hyphen
      is an error asking for a UUID. The only escapes in a string are a
      backslash before a double quote or before another backslash.
    - A row is one or more comma-separated attribute values in braces, as in
      [{id: 1, users.name: "Alice"}]. Each is an attribute name, bare or
      qualified, followed directly by a colon and then a literal. A row's values
      must be literals, not expressions.
    - A relation is one or more comma-separated rows in brackets, as in
      [[{id: 1}, {id: 2}]]. [[]] is an error, since it has no rows to give the
      relation a type.
    - A relation can instead be written as a heading directly followed by
      positional rows in brackets, as in [{id, name}[(1, "Alice"), (2, "Bob")]].
      A heading is one or more comma-separated attribute names in braces, each
      optionally followed by a colon and a type name, as in [{id: int64, name}].
      A positional row is one or more comma-separated literals in parentheses.
      There may be no rows, as in [{id: int64}[]]. Braces not directly followed
      by an opening bracket are a row, so [{id, name}] and [{id} [(1)]] are
      errors asking for a value.
    - A type name is [int64], [string], [bool] or [uuid], optionally followed
      straight away by [?] for a type whose value may be missing, as in
      [string?]. A second [?], as in [string??], fails with
      [a type can be optional only once].
    - A row type is braces whose first attribute has a type, not directly
      followed by an opening bracket, as in [{id: int64, name: string}]. Every
      attribute needs a type.
    - A relation type is a row type in brackets, as in
      [[{id: int64, name: string}]]. Brackets whose first braces start with a
      typed attribute hold a relation type, so [[{id: int64}, {id: 1}]] is an
      error.
    - A key may follow the closing bracket of a relation or a relation type, as
      in [{id, name}[(1, "Alice")] key {id}] or [[{id: int64}] key {id}]: [key],
      then one or more comma-separated attribute names in braces. It follows the
      bracket because it belongs to the whole relation, and so that types and
      rows have one rule. A query's result can't be given one, since every row
      would need checking. A second key is an error, as is a key inside a
      relation's own braces, after a row or a row type, or after a query such as
      [authors]. [key] isn't reserved, since only reserved words can otherwise
      come after a bracket, so an attribute or table can be called [key].
    - A default is a value, [??], then a second value, as in [phone ?? ""]. It
      binds tighter than a comparison, so [age ?? 0 > 18] compares the defaulted
      value, and chains to the right, so [a ?? b ?? c] means [a ?? (b ?? c)].
    - A comparison is two values joined by [=], [<>], [<], [<=], [>] or [>=].
      Either value may be a default. Comparisons don't chain, so [1 < id < 3] is
      an error.
    - An [in] is a value, [in], then a second value, which lowering takes as a
      relation, as in [author_id in (authors | project id)]. The first value may
      be a default. It binds as a comparison does, and doesn't chain either.
    - A boolean expression combines comparisons, or single values, with [not],
      [and] and [or]. From tightest to loosest: comparisons and [in], then
      [not], then [and], then [or], so [not a = 1 or b and c] means
      [(not (a = 1)) or (b and c)]. [and] and [or] group from the left.
    - A call is a name followed by a parenthesised, comma-separated list of
      arguments, as in [cross(users, orders)]. A trailing comma is an error. The
      list may be empty.
    - An argument is an expression, optionally preceded by a label: a name
      followed directly by a colon, as in [on: matches].
    - A call without parentheses is a name, whitespace, then comma-separated
      arguments running to the next [|], the closing parenthesis, or the end of
      the input, as in [restrict users, active]. It can only start a query, the
      inside of grouping parentheses, or a stage. Anywhere else, a bare name
      followed by a value is the error "a call inside an argument needs
      parentheses", and a space before a call's parenthesis doesn't matter.
    - A stage is [|] followed by a call, a call without parentheses, or a bare
      name, which is a call with no other arguments. The pipe passes the value
      on its left as the call's first argument, so [a | f(b)] and [a | f b] both
      parse exactly as [f(a, b)], and [a | f] as [f(a)]. No pipe node appears in
      the AST.
    - At the start of a query or a stage, spacing decides what a parenthesis
      after a name means. [f(a) and b] calls [f] with [a], while [f (a) and b]
      is a call without parentheses whose one argument is [(a) and b]. In a
      stage, a boolean or comparison operator, or [in], straight after a call's
      parentheses is an error suggesting the space, since [a | f(b) and c] can't
      mean anything else.

    Whitespace around the input, and around arguments, commas, pipes and
    operators, is ignored. The parser doesn't know which functions exist;
    {!Lower} checks that. *)

module Surface_parsing := Dovetail_surface_parsing

val parse : string -> (Ast.t, Surface_parsing.Parse.error) result
(** [parse input] parses [input] as a complete query. The whole input must be
    consumed, so trailing text is an error, as is empty input. An error's
    message names the first thing that went wrong, such as ["expected `)`"] or
    ["`and` is a reserved word"]. A failure found only after reading a whole
    word, such as a reserved word, is placed just after the word. *)
