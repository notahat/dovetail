(** Logical-to-physical translation.

    [translate] picks a physical execution strategy for each logical operator.
    Most operators map one-for-one (a {!Logical.Scan} becomes a
    {!Physical.Full_scan}, [Logical.Restrict] becomes [Physical.Filter], and so
    on), but the layer also hosts the rewrite rules that recognise patterns
    worth executing as something other than the literal translation: an equality
    on a key becomes [Key_lookup], limits on a key become [Key_range_scan], and
    a restrict over a cross product becomes a join: a [Key_lookup_join] or a
    [Hash_join] when it has an equality between an attribute of each side, and a
    [Nested_loop_join] otherwise.

    {!Key_access} holds the rules for reading a table by its key, and
    {!Join_choice} the ones for joins. This module walks the plan, applies them,
    and puts any conditions they didn't use in a [Filter] above.

    These rules only match particular shapes of plan. {!Simplify} runs first,
    and rearranges the plan so that more of it has those shapes. *)

open Dovetail_core

val translate :
  find_table_kind:(string -> Relation.kind option) ->
  find_row_count:(string -> int option) ->
  Logical.t ->
  Physical.t
(** [translate ~find_table_kind ~find_row_count plan] rewrites [plan] into an
    equivalent physical plan.

    Relation-tree rewrites: [Scan] maps to [Full_scan]; [Restrict] to [Filter];
    [Project] to [Project]; [Cross_product] to [Cross_product].
    [Restrict (Scan t, pred)] becomes a [Key_lookup] or a [Key_range_scan] if
    [pred] says enough about [t]'s key, as {!Key_access} describes.
    [Restrict (Cross_product (L, R), pred)] becomes a join: the one
    {!Join_choice} picks, or a [Nested_loop_join] if it finds no equality
    between the sides.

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

    [find_row_count] gives how many rows a table has, for {!Join_choice}. If it
    doesn't know a table that one of a join's sides reads, and the join's
    condition has an equality between two attributes, [translate] raises
    [Invalid_argument].

    Moving the parts of [pred] that use only one input down onto that input is
    {!Simplify}'s job. *)
