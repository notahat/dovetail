(** Choosing how to run a join that matches rows on an equality.

    A join pairs up the rows of its two sides. When its condition equates an
    attribute of one side with an attribute of the other, there are better ways
    to run it than trying every pair, and this module picks one:

    - a [Lookup_join] looks up each row of one side, the outer, in the other,
      the inner, by the inner's key, or the start of it, or through an index;
    - a [Hash_join] reads both sides, holding the one likely to have fewer rows
      in memory. It matches on a side's key if it can, because then each row has
      at most one match.

    A join with no such equality is {!Translate}'s to run, as a
    [Nested_loop_join].

    When it can use more than one, it picks the one that {!Row_estimate} says
    reads the fewest rows, counting each lookup as one read, as well as the rows
    it finds by the start of a key, and twice the rows it finds through an
    index. Lookups win a tie. The estimate can be wrong, but every join gives
    the same rows, though perhaps in a different order.

    It looks rows up by just the start of a key, or through an index, only from
    the whole key of another table, as in [orders.id = items.order_id]. Each
    item then matches at most one order. Without that, many rows of the outer
    could look up the same rows again and again: with the key [tenant, seq] and
    only one tenant, every lookup by [tenant] would read the whole table. An
    index needs more: no two rows of the outer can have the same value for that
    key. Joining logins to users and then to orders wouldn't use an index to
    find the orders, because each user is there once for every login.

    So an index finds each row at most once, and it only ever replaces reading
    the inner in full, as it does in {!Access_path}. A wrong estimate then costs
    little: finding every row of a table through an index takes about twice as
    long as reading the table in full for a hash join. The join doesn't look
    rows up in the inner through an index if it could look them up by key, or if
    the inner has a condition that lets {!Access_path} read only part of it.
    Either could take reading only a few rows, and the estimate can't tell, so
    there would be no limit to how much slower the join could be. The cost is
    that some joins read most of a table through one index when another would
    have found a few rows.

    In a subquery, it looks rows up whenever it can, whatever the estimate. A
    subquery often stops at the first row it finds, and can run once for every
    row of the query around it. A lookup join reads only the matches of one
    outer row at a time, but a hash join has to read a whole side before it
    gives a row.

    The sides are read through a key or an index where they can be, as
    {!Access_path} describes, but only once the join is chosen, so that reading
    part of a side never stops the join from looking rows up in it by key. *)

open Dovetail_core

val choose :
  find_table:(string -> Table_summary.t option) ->
  is_in_subquery:bool ->
  left:Physical.t ->
  right:Physical.t ->
  Logical.t Expression.t ->
  (Physical.t * Logical.t Expression.t list) option
(** [choose ~find_table ~is_in_subquery ~left ~right predicate] is a join of
    [left] and [right] on one of the conjuncts of [predicate], with the other
    conjuncts, which the caller must still check against the joined rows.
    Returns [None] if no conjunct equates an attribute of each side.

    [left] and [right] must be translated, but not yet reading only part of a
    table. The join's rows have the left side's attributes first, whichever side
    is read first.

    A [Lookup_join] by key is possible if a conjunct equates the first attribute
    of one side's key, bare or qualified, with an attribute of the other side.
    It uses as many of the key's attributes after that, in declared order, as
    have a conjunct like it. If they aren't the whole key, the attributes
    they're equated with must be the whole key of a table, as {!Key_origin}
    finds it. A [Lookup_join] through an index is possible if a conjunct equates
    the indexed attribute with a key of the other side's rows, as
    {!Key_origin.is_key_of_rows} finds it, one by key isn't possible, and
    {!Access_path} wouldn't read only part of the side. The side with the key or
    the index must be a [Full_scan], with at most a rename and then a filter
    over it, and the filter can't have a subquery that runs [Once_per_row]. A
    [Hash_join] is always possible.

    Raises [Invalid_argument] if [predicate] has an equality between two
    attributes, and [find_table] doesn't know a table that one of the sides
    reads. *)
