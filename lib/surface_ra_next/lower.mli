(** Lowering from the redesigned surface's AST to a logical plan.

    Lowering replaces each AST node with the relational-algebra operator it
    means, so later stages work with the algebra rather than with how the query
    was written. A call is matched to an operator by its name, and its arguments
    are checked against what that operator takes.

    Each argument is lowered according to the kind of argument its operator
    takes: a relation, such as both of [cross]'s arguments, an expression, such
    as [restrict]'s predicate, an attribute name, such as each of [project]'s
    attributes, or a table reference, such as [insert]'s [into:]. A bare name
    means a table in a relation position and an attribute in an expression
    position, and a table reference must be a bare name. Whether a named table
    or attribute exists, and whether an expression's types fit, are checked
    later, by typecheck. *)

module Plan := Dovetail_plan

val lower : Ast.t -> Plan.Logical.t
(** [lower ast] is the logical plan for [ast], which must be a relation. A name
    becomes a scan of the table with that name, except the built-in [tables],
    which lists the catalog's tables as [[{name: string}]], [cross(a, b)]
    becomes the cross product of [a] and [b], and [restrict(r, p)] keeps the
    rows of [r] for which [p] holds. [project(r, a, b)] keeps the named
    attributes of [r], in that order, and [project(r, a as c)] renames [a] to
    [c], keeping its qualifier. [join(a, b, on: p)] becomes the cross product of
    [a] and [b] restricted by [p], since the plan has no join of its own.
    [type(r)] is the type of [r]. [insert(r, into: t)] writes the rows of [r] to
    the table [t]. [create(r, t)] makes a table [t] from [r], seeded with its
    rows for a relation and empty for a relation type, and [drop(t)] removes the
    table [t]. A row literal becomes a row literal plan, which typecheck rejects
    where an operator needs a relation. A relation literal with named rows takes
    its types from its first row, and has no key; the other rows may list the
    same attributes in any order. A relation literal with a heading takes each
    attribute's type from the heading where one is given, and otherwise from the
    first row. Its key is the attributes marked [key], if any. A row type or
    relation type becomes a plan that yields that type, and a relation type's
    key is its attributes marked [key], if any.

    Raises [Failure] for a call to an unknown function, or a call whose
    arguments don't fit its function: the wrong number, a label the function
    doesn't take or lacks, an expression where it takes a relation, a call, row,
    relation or type where it takes an expression, or anything but a name where
    it takes an attribute name or a table reference. [type] of a [type] or of a
    type literal fails too, as does [create] with a built-in name such as
    [tables], and a row, heading or type with an attribute written twice, a
    relation literal whose named rows have different attributes, a positional
    row whose length differs from its heading's, or an empty relation with an
    untyped attribute. [as] fails anywhere but on an attribute in [project]'s
    list, where it renames the attribute, or on a relation, where it gives every
    attribute the new qualifier. Also raises [Failure] when the whole query is
    an expression rather than a relation. *)
