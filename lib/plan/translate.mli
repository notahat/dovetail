(** Logical-to-physical translation.

    [translate] picks a physical execution strategy for each logical operator.
    Most operators map one-for-one (a {!Logical.Scan} becomes a
    {!Physical.Full_scan}, [Logical.Restrict] becomes [Physical.Filter], and so
    on), but the layer also hosts the rewrite rules that recognise patterns
    worth executing as something other than the literal translation: an equality
    on a key becomes [Key_lookup], limits on a key or an equality on an indexed
    attribute become [Index_scan], and a restrict over a cross product becomes a
    join: a [Lookup_join] or a [Hash_join] when it has an equality between an
    attribute of each side, and a [Nested_loop_join] otherwise.

    {!Access_path} holds the rules for reading a table by its key or an index,
    and {!Join_choice} the ones for joins. This module walks the plan, applies
    them, and puts any conditions they didn't use in a [Filter] above.

    These rules only match particular shapes of plan. {!Simplify} runs first,
    and rearranges the plan so that more of it has those shapes. *)

val translate :
  find_table:(string -> Table_summary.t option) -> Logical.t -> Physical.t
(** [translate ~find_table plan] rewrites [plan] into an equivalent physical
    plan.

    Relation-tree rewrites: [Scan] maps to [Full_scan]; [Restrict] to [Filter];
    [Project] to [Project]; [Cross_product] to [Cross_product].
    [Restrict (Scan t, pred)] becomes a [Key_lookup] or an [Index_scan] if
    [pred] says enough about [t]'s key or an indexed attribute, as
    {!Access_path} describes. [Restrict (Cross_product (L, R), pred)] becomes a
    join: the one {!Join_choice} picks, or a [Nested_loop_join] if it finds no
    equality between the sides.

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

    [find_table] gives the rewrites a table's key and indexes, so they can
    recognise their patterns. It also gives how many rows the table has, and
    which index takes the fewest reads, so that {!Access_path} and
    {!Join_choice} can choose how to read and join tables. Finding that out
    searches the indexes, so translating can take longer the more rows a table
    has. It also gives the row kinds that marking a subquery and choosing a
    join's attributes need. If it knows no tables, that just stops the rewrites
    that use a key or an index. But a subquery with outer references, or a join
    whose condition has an equality between two attributes, needs the tables
    involved, so [translate] then raises [Invalid_argument].

    Moving the parts of [pred] that use only one input down onto that input is
    {!Simplify}'s job. *)
