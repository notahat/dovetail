(** Choosing how to run a join that matches rows on an equality.

    A join pairs up the rows of its two sides. When its condition equates an
    attribute of one side with an attribute of the other, there are better ways
    to run it than trying every pair, and this module picks one:

    - a [Key_lookup_join] looks up each row of one side, the outer, in the
      other, the inner, by the inner's key or the start of it;
    - a [Hash_join] reads both sides, holding the one likely to have fewer rows
      in memory. It matches on a side's key if it can, because then each row has
      at most one match.

    A join with no such equality is {!Translate}'s to run, as a
    [Nested_loop_join].

    When it can use more than one, it picks the one that {!Row_estimate} says
    reads the fewest rows, counting each lookup as one read, as well as the rows
    it finds by the start of a key. Lookups win a tie. The estimate can be
    wrong, but every join gives the same rows, though perhaps in a different
    order.

    It looks rows up by just the start of a key only from the whole key of
    another table, as in [orders.id = items.order_id]. Each item then matches at
    most one order. Without that, many rows of the outer could look up the same
    rows again and again: with the key [tenant, seq] and only one tenant, every
    lookup by [tenant] would read the whole table.

    In a subquery, it looks rows up by key whenever it can, whatever the
    estimate. A subquery often stops at the first row it finds, and can run once
    for every row of the query around it. A key lookup join reads only the
    matches of one outer row at a time, but a hash join has to read a whole side
    before it gives a row.

    The sides are read through their keys where they can be, as {!Key_access}
    describes, but only once the join is chosen, so that reading a range of a
    side never stops the join from looking rows up in it by key. *)

open Dovetail_core

val choose :
  find_table_kind:(string -> Relation.kind option) ->
  find_row_count:(string -> int option) ->
  is_in_subquery:bool ->
  left:Physical.t ->
  right:Physical.t ->
  Logical.t Expression.t ->
  (Physical.t * Logical.t Expression.t list) option
(** [choose ~find_table_kind ~find_row_count ~is_in_subquery ~left ~right
     predicate] is a join of [left] and [right] on one of the conjuncts of
    [predicate], with the other conjuncts, which the caller must still check
    against the joined rows. Returns [None] if no conjunct equates an attribute
    of each side.

    [left] and [right] must be translated, but not yet reading a range of a key.
    The join's rows have the left side's attributes first, whichever side is
    read first.

    A [Key_lookup_join] is possible if a conjunct equates the first attribute of
    one side's key, bare or qualified, with an attribute of the other side. It
    uses as many of the key's attributes after that, in declared order, as have
    a conjunct like it. If they aren't the whole key, the attributes they're
    equated with must be the whole key of a table, as {!Key_origin} finds it.
    The side with the key must be a [Full_scan], with at most a rename and then
    a filter over it, and the filter can't have a subquery that runs
    [Once_per_row]. A [Hash_join] is always possible.

    [find_row_count] gives how many rows a table has. Raises [Invalid_argument]
    if [predicate] has an equality between two attributes, and [find_table_kind]
    or [find_row_count] doesn't know a table that one of the sides reads. *)
