(** Lower the SQL surface AST into the shared logical relational-algebra plan.

    {!Lower.lower} maps a {!Ast.t} onto a {!Dovetail_plan.Logical.t}. The SQL
    surface and the relational-algebra surface lower to the *same* logical plan;
    this is where SQL's vocabulary ([SELECT] / [FROM]) is translated into the
    algebraic operators ([Scan] / [Requalify] / [Cross_product] / [Restrict] /
    [Project]).

    Each table in [FROM] lowers to a [Scan], wrapped in a [Requalify] when it
    has an alias, so the alias qualifies its columns in place of the table's
    name, as RA's [as] does. Several entries combine left to right in
    [Cross_product]s. [a JOIN b ON p] lowers to a [Restrict] by [p] over the
    [Cross_product] of [a] and [b], and [CROSS JOIN] to a bare [Cross_product].
    So a join, whether written with [JOIN ... ON] or the old way, with its
    condition in [WHERE], is the same plan the relational-algebra [join] lowers
    to, and later stages turn it into an key lookup or hash join where they can.
    An [ON] condition sees only the tables joined so far, since its [Restrict]
    sits over just those.

    [SELECT *] is the identity over its FROM/WHERE sub-plan -- it lowers with no
    [Project] node, preserving the input's key and set/bag tag, exactly as a
    relational-algebra pipeline that omits its [project] step does. A [WHERE]
    predicate lowers to a [Restrict] wrapping the tables; the predicate maps
    onto the shared {!Dovetail_core.Expression.t} (both [<>] and [!=] having
    already been collapsed to [Not_equal] by the parser). A column-list select
    lowers to a [Project] over that FROM/WHERE sub-plan, keeping the columns in
    the order written. [users.*] lowers to an entry for every attribute with the
    qualifier [users], which the plan expands once it knows the input's kind,
    since lowering doesn't see the schema. *)

module Plan := Dovetail_plan

val lower : Ast.t -> Plan.Logical.t
(** [lower ast] lowers a parsed SQL statement to a logical plan.
    [SELECT * FROM <table>] lowers to [Scan { table_name; _ }], and [FROM a, b]
    to [Cross_product { left = Scan a; right = Scan b; _ }]; a
    [WHERE <predicate>] wraps that in [Restrict { input; predicate; _ }]; a
    column-list select wraps the result in [Project { input; attributes; _ }],
    preserving column order. The predicate's kind discipline (it must resolve to
    [Bool]) and the projected columns' existence are enforced later, by
    {!Plan.Typecheck}, exactly as for the relational-algebra surface. Each
    operator is [written_as] the clause it came from, [from], [join], [on],
    [cross join], [where] or [select], so typecheck's errors name the clause. *)
