(** Logical-to-physical translation.

    [translate] picks a physical execution strategy for each logical operator.
    Most operators map one-for-one (a {!Logical.Scan} becomes a
    {!Physical.FullScan}, [Logical.Restrict] becomes [Physical.Filter], and so
    on), but the layer also hosts the rewrite rules that recognise patterns
    worth executing as something other than the literal translation: an equality
    on a primary key becomes [IndexLookup], and a restrict over a cross product
    becomes a [NestedLoopJoin] (further folded into [IndexedNestedLoopJoin] when
    the join is on a primary key).

    These rules only match particular shapes of plan. {!Simplify} runs first,
    and rearranges the plan so that more of it has those shapes. *)

open Dovetail_core

val translate :
  catalog:(string -> Relation.kind option) -> Logical.t -> Physical.t
(** [translate ~catalog plan] rewrites [plan] into an equivalent physical plan.

    Relation-tree rewrites: [Scan] maps to [FullScan]; [Restrict] to [Filter];
    [Project] to [Project]; [CrossProduct] to [CrossProduct]. The first
    non-structural rewrite is [Restrict (CrossProduct (L, R), pred)] ->
    [NestedLoopJoin (L, R, pred)]. The [IndexLookup] rewrite on
    [Restrict (Scan t, pk = K)] is why the catalog handle is needed. It also
    works when [t] is renamed, giving a [Requalify] over the [IndexLookup]. The
    key must then be bare or have the new qualifier: in a subquery, [t]'s own
    name can mean an enclosing row.

    [Insert], [Create_table] and the other write operators translate
    structurally. [plan] must already have passed {!Typecheck}, which owns the
    checks on table existence and on an insert source's columns and kinds, so
    translation validates nothing and does not fail.

    [catalog] is consulted only by the rewrites, which need a table's primary
    key to recognise their patterns. A callback returning [None] for every name
    is harmless: the rewrites just don't fire.

    The [NestedLoopJoin] rewrite fires on shape alone -- it does not inspect
    which inputs [pred] references. Moving the parts of [pred] that use only one
    input down onto that input is {!Simplify}'s job. *)
