(** Lowering from the relational-algebra surface's AST to a logical plan.

    Lowering replaces each AST node with the relational-algebra operator it
    means, so later stages work with the algebra rather than with how the query
    was written. A call is matched to an operator by its name, and its arguments
    are checked against what that operator takes.

    Each argument is lowered according to the kind of argument its operator
    takes: a relation, such as both of [cross]'s arguments, an expression, such
    as [restrict]'s predicate, an attribute name, such as each of [project]'s
    attributes, or a table name, such as [insert]'s [into:]. A bare name means a
    table in a relation position and an attribute in an expression position, and
    a table name must be a bare name. Whether a named table or attribute exists,
    and whether an expression's types fit, are checked later, by typecheck. A
    key's attributes are the exception. The literal or type that has the key
    also lists the attributes, so they're checked here. *)

module Plan := Dovetail_plan

val lower : Ast.t -> Plan.Logical.t
(** [lower ast] is the logical plan for [ast], a whole query.

    A query that is an expression, such as [1 = 1] or [only(r)], becomes a plan
    that yields its value, read outside any row; so does [type]'s argument. A
    bare name there is still a table, not an attribute.

    Names and operators:
    - A name is a scan of the table with that name, except the built-in
      [tables], which lists the catalog's tables as [[{name: string}]].
    - [cross(a, b)] is the cross product of [a] and [b].
    - [restrict(r, p)] keeps the rows of [r] for which [p] holds. [where] is
      another name for it.
    - [project(r, a, b)] keeps the named attributes of [r], in that order, and
      [project(r, a as c)] renames [a] to [c], keeping its qualifier. [select]
      is another name for it.
    - [join(a, b, on: p)] is the cross product of [a] and [b] restricted by [p],
      since the plan has no join of its own.
    - [type(r)] is the type of [r], a relation, row or expression.
    - [insert(r, into: t)] writes the rows of [r] to the table [t], and yields
      the rows it wrote.
    - [create(r, t)] makes a table [t] from [r], seeded with its rows for a
      relation and empty for a relation type, and yields the name of [t].
      [create(r, t, generate: a)] also has [t] generate a value for its
      attribute [a] when an insert leaves it out.
    - [index(t, on: a)] makes an index on the attribute [a] of the table [t],
      and yields both names.
    - [drop(t)] removes the table [t], and yields its name.
    - [r as q] gives every attribute of [r] the qualifier [q].
    - In an expression, [exists(r)] is true when [r] has any rows, [x in r] when
      the value [x] appears in [r], and [only(r)] is the single value of [r].
      Each holds [r] as a subquery.

    Literals:
    - A row literal becomes a row literal plan, which typecheck rejects where an
      operator needs a relation.
    - A relation literal with named rows takes its attributes from its first
      row. The other rows may list the same attributes in any order. Each
      attribute's type is that of its values across every row: a [T], or a [T?]
      when some of them are [none].
    - A relation literal with a heading takes each attribute's type from the
      heading where one is given, and otherwise from its values, as for named
      rows.
    - A row type or relation type becomes a plan that yields that type.
    - A relation's key, or a relation type's, is the attributes named in
      [key {...}], if it has one.

    Raises [Failure] for:
    - a call to an unknown function;
    - a call whose arguments don't fit its function: the wrong number, a label
      the function doesn't take or lacks, or an argument on the wrong rung, such
      as a scalar where it takes a relation, or anything but a name where it
      takes an attribute name or a table name;
    - [type] of a [type] or of a type literal;
    - [create] with a built-in name such as [tables], or with more than one
      [generate:] or one that isn't a bare name;
    - [index] with an [on:] that isn't a bare name;
    - a key that names an attribute the relation doesn't have, or names one
      twice;
    - a row, heading or type with an attribute written twice, a relation literal
      whose named rows have different attributes, a positional row whose length
      differs from its heading's, or an untyped attribute in an empty relation
      or with only [none] for values;
    - [as] anywhere but on an attribute in [project]'s list or on a relation.

    Each message starts with what the user wrote: the function as they spelled
    it ([where:] rather than [restrict:]), the kind of literal
    ([relation literal:], [row type:]), or [expression:] for a whole query that
    is an expression. For example: [frobnicate: unknown function],
    [cross: expected 2 arguments, got 1],
    [cross: expected a relation, got a scalar],
    [join: expected `join(left, right, on: predicate)`],
    [insert: expected `insert(source, into: table)`] and
    [create: "tables" is a built-in name]. *)
