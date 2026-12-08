(** Logical-to-physical translation.

    [translate] picks a physical execution strategy for each logical operator.
    Most operators map one-for-one (a {!Logical.Scan} becomes a
    {!Physical.FullScan}, [Logical.Restrict] becomes [Physical.Filter], and so
    on), but the layer also hosts the rewrite rules that recognise patterns
    worth executing as something other than the literal translation: an equality
    on a primary key becomes [IndexLookup], and a restrict over a cross product
    becomes a join: an [IndexedNestedLoopJoin] when the join is on a primary
    key, a [HashJoin] when it has an equality between an attribute of each side,
    and a [NestedLoopJoin] otherwise.

    These rules only match particular shapes of plan. {!Simplify} runs first,
    and rearranges the plan so that more of it has those shapes. *)

open Dovetail_core

val translate :
  catalog:(string -> Relation.kind option) -> Logical.t -> Physical.t
(** [translate ~catalog plan] rewrites [plan] into an equivalent physical plan.

    Relation-tree rewrites: [Scan] maps to [FullScan]; [Restrict] to [Filter];
    [Project] to [Project]; [CrossProduct] to [CrossProduct].
    [Restrict (Scan t, pk = K)] becomes an [IndexLookup]. It also works when [t]
    is renamed, giving a [Requalify] over the [IndexLookup]. The key must then
    be bare or have the new qualifier: in a subquery, [t]'s own name can mean an
    enclosing row. [Restrict (CrossProduct (L, R), pred)] becomes a join, as
    described below.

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

    [catalog] gives the rewrites a table's primary key, so they can recognise
    their patterns, and gives the row kinds that marking a subquery and choosing
    a join's key need. A callback returning [None] for every name just stops the
    key-lookup rewrites firing. But a subquery with outer references, or a join
    whose condition has an equality between two attributes, needs the kinds of
    the tables involved, so [translate] then raises [Failure] as
    {!Physical.kind_of} does.

    A join is an [IndexedNestedLoopJoin] if a conjunct of [pred] equates one
    side's single-attribute [Int64] primary key with an attribute of the other
    side. Otherwise it's a [HashJoin] if a conjunct equates an attribute of each
    side, and a [NestedLoopJoin] if none does. The conjunct a join uses is its
    key; the other conjuncts go in a [Filter] above the join. Moving the parts
    of [pred] that use only one input down onto that input is {!Simplify}'s job.
*)
