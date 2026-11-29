(** Lowering from the redesigned surface's AST to a logical plan.

    Lowering replaces each AST node with the relational-algebra operator it
    means, so later stages work with the algebra rather than with how the query
    was written. A call is matched to an operator by its name, and its arguments
    are checked against what that operator takes. Whether a named table exists
    is checked later, by typecheck. *)

module Plan = Dovetail_plan

val lower : Ast.t -> Plan.Logical.t
(** [lower ast] is the logical plan for [ast]. A name becomes a scan of the
    table with that name, and [cross(a, b)] becomes the cross product of [a] and
    [b].

    Raises [Failure] for a call to an unknown function, or a call whose
    arguments don't fit its function: the wrong number, or a label the function
    doesn't take. *)
