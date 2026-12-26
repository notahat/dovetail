(** Finding the table that some attributes of a plan's rows are the key of, and
    whether they're still a key of those rows.

    A row of a table has a key that no other row has, but once the table is
    joined to others, the plan's rows may no longer have that key: several can
    come from one row of the table. The attributes are still the same, though,
    so they still say which row of the table each one came from. This module
    recognises them.

    {!Join_choice} uses it to decide when to look rows up by the start of a key
    or through an index made with [index], and {!Row_estimate} to guess how many
    rows each lookup finds. *)

open Dovetail_core

val find_table_keyed_by :
  find_table:(string -> Table_summary.t option) ->
  Physical.t ->
  Row.attribute_reference list ->
  string option
(** [find_table_keyed_by ~find_table plan references] is the name of a table
    that [plan] reads, whose whole key is among the attributes that [references]
    name in [plan]'s rows. A table that's read twice, under two names, counts as
    two: half of the key from each isn't a key.

    It sees through joins, renames and filters. It doesn't see through a
    projection, which could have renamed the attributes, so it returns [None]
    then, as it does if there's no such table. *)

val is_key_of_rows :
  find_table:(string -> Table_summary.t option) ->
  Physical.t ->
  Row.attribute_reference list ->
  bool
(** [is_key_of_rows ~find_table plan references] is true if no two of [plan]'s
    rows can have the same values for [references], because they include the
    whole key of a table, and no join repeats that table's rows.

    A join on an equality keeps one side's rows from being repeated when it
    matches them with a key of the other side's rows. Joining orders to the
    customer who made each one doesn't repeat an order, but it does repeat a
    customer with several orders.

    It's false when it can't tell. It never looks for a key made of attributes
    from both sides of a join, and it takes a [Cross_product] or
    [Nested_loop_join] to repeat the rows of both sides. *)
