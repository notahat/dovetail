(** Logical-to-physical translation.

    [translate] picks a physical execution strategy for each logical operator.
    Most operators map one-for-one (a {!Logical.Scan} becomes a
    {!Physical.Full_scan}, [Logical.Restrict] becomes [Physical.Filter], and so
    on), but the layer also hosts the rewrite rules that recognise patterns
    worth executing as something other than the literal translation: an equality
    on a key becomes [Key_lookup], limits on a key become [Key_range_scan], and
    a restrict over a cross product becomes a join: a [Key_lookup_join] when the
    join is on a key, a [Hash_join] when it has an equality between an attribute
    of each side, and a [Nested_loop_join] otherwise.

    These rules only match particular shapes of plan. {!Simplify} runs first,
    and rearranges the plan so that more of it has those shapes. *)

open Dovetail_core

val translate :
  find_table_kind:(string -> Relation.kind option) -> Logical.t -> Physical.t
(** [translate ~find_table_kind plan] rewrites [plan] into an equivalent
    physical plan.

    Relation-tree rewrites: [Scan] maps to [Full_scan]; [Restrict] to [Filter];
    [Project] to [Project]; [Cross_product] to [Cross_product].
    [Restrict (Scan t, key = K)] becomes a [Key_lookup]. A key of several
    attributes needs an equality for each one, in any order. It also works when
    [t] is renamed, giving a [Requalify] over the [Key_lookup]. The key must
    then be bare or have the new qualifier: in a subquery, [t]'s own name can
    mean an enclosing row. [Restrict (Cross_product (L, R), pred)] becomes a
    join, as described below.

    A restrict on [t] that doesn't give the whole key becomes a [Key_range_scan]
    if it limits the start of the key: equalities with literals for the first
    few attributes, in declared order, and then at most one lower and one upper
    limit on the next. Of several limits on the same side, it uses the first
    written, even if another is tighter. The conjuncts it doesn't use stay in a
    [Filter] above it. The sides of a join become range scans only after the
    join is chosen, so a range never stops a join from looking rows up by key.

    [Insert], [Create_table] and the other write operators translate
    structurally. [plan] must already have passed {!Typecheck}, which owns the
    checks on table existence and on an insert source's attributes and kinds, so
    translation validates nothing.

    Each subquery is marked with how often it needs to run. It's [Once] unless
    one of its outer references, as {!Outer_references} finds them, names the
    row its expression is evaluated against: a filter's input row, a join's
    combined row, or a key lookup's row. Then it's [Once_per_row]. A subquery in
    a whole query that is an expression is evaluated outside any row, so it's
    always [Once].

    [find_table_kind] gives the rewrites a table's key, so they can recognise
    their patterns, and gives the row kinds that marking a subquery and choosing
    a join's attributes need. It has the same form {!Physical.relation_kind_of}
    takes, since translate passes it on. A callback returning [None] for every
    name just stops the rewrites that use a key. But a subquery with outer
    references, or a join whose condition has an equality between two
    attributes, needs the kinds of the tables involved, so [translate] then
    raises [Invalid_argument] as {!Physical.relation_kind_of} does.

    A join is a [Key_lookup_join] if a conjunct of [pred] equates one side's
    single-attribute key, bare or qualified, with an attribute of the other
    side. The side with the key must be a [Full_scan], with at most a rename and
    then a filter over it, and the filter can't have a subquery that runs
    [Once_per_row]. Otherwise the join is a [Hash_join] if a conjunct equates an
    attribute of each side, and a [Nested_loop_join] if none does. The conjunct
    a join uses is its join condition; the other conjuncts go in a [Filter]
    above the join. Moving the parts of [pred] that use only one input down onto
    that input is {!Simplify}'s job. *)
