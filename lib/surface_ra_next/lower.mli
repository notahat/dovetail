(** Lowering from the redesigned surface's AST to a logical plan.

    Lowering replaces each AST node with the relational-algebra operator it
    means, so later stages work with the algebra rather than with how the query
    was written. A call is matched to an operator by its name, and its arguments
    are checked against what that operator takes.

    Each argument is lowered according to the kind of argument its operator
    takes: a relation, such as both of [cross]'s arguments, or an expression,
    such as [restrict]'s predicate. A bare name means a table in a relation
    position and an attribute in an expression position. Whether a named table
    or attribute exists, and whether an expression's types fit, are checked
    later, by typecheck. *)

module Plan = Dovetail_plan

val lower : Ast.t -> Plan.Logical.t
(** [lower ast] is the logical plan for [ast], which must be a relation. A name
    becomes a scan of the table with that name, [cross(a, b)] becomes the cross
    product of [a] and [b], and [restrict(r, p)] keeps the rows of [r] for which
    [p] holds.

    Raises [Failure] for a call to an unknown function, or a call whose
    arguments don't fit its function: the wrong number, a label the function
    doesn't take, an expression where it takes a relation, or a call where it
    takes an expression. Also raises [Failure] when the whole query is an
    expression rather than a relation. *)
