(** Lower the SQL surface AST into the shared logical relational-algebra IR.

    {!Lower.lower} maps a {!Ast.t} onto a {!Dovetail_plan.Logical.t}. The SQL
    surface and the relational-algebra surface lower to the *same* logical IR;
    this is where SQL's vocabulary ([SELECT] / [FROM]) is translated into the
    algebraic operators ([Scan] / [Requalify] / [CrossProduct] / [Restrict] /
    [Project]).

    Each table in [FROM] lowers to a [Scan], wrapped in a [Requalify] when it
    has an alias, so the alias qualifies its columns in place of the table's
    name, as RA's [as] does. Several tables combine left to right in
    [CrossProduct]s. A join written the old way, with its condition in [WHERE],
    is then the same plan the relational-algebra [join] lowers to, so later
    stages turn it into an indexed or hash join where they can.

    [SELECT *] is the identity over its FROM/WHERE sub-plan -- it lowers with no
    [Project] node, preserving the input's primary key and set/bag tag, exactly
    as a relational-algebra pipeline that omits its [project] step does. A
    [WHERE] predicate lowers to a [Restrict] wrapping the tables; the predicate
    maps onto the shared {!Dovetail_core.Expression.t} (both [<>] and [!=]
    having already been collapsed to [NotEqual] by the parser). A column-list
    select lowers to a [Project] over that FROM/WHERE sub-plan, keeping the
    columns in the order written. *)

module Plan := Dovetail_plan

val lower : Ast.t -> Plan.Logical.t
(** [lower ast] lowers a parsed SQL statement to a logical plan.
    [SELECT * FROM <table>] lowers to [Scan { table }], and [FROM a, b] to
    [CrossProduct { left = Scan a; right = Scan b }]; a [WHERE <predicate>]
    wraps that in [Restrict { input; predicate }]; a column-list select wraps
    the result in [Project { input; columns }], preserving column order. The
    predicate's kind discipline (it must resolve to [Bool]) and the projected
    columns' existence are enforced later, by {!Plan.Typecheck}, exactly as for
    the relational-algebra surface. Each operator is [written_as] the clause it
    came from, [from], [where] or [select], so typecheck's errors name the
    clause. *)
