(** Finding the table that some attributes of a plan's rows are the key of.

    A row of a table has a key that no other row has, but once the table is
    joined to others, the plan's rows no longer have that key: several can come
    from one row of the table. The attributes are still the same, though, so
    they still say which row of the table each one came from. This module
    recognises them.

    {!Join_choice} uses it to decide when to look rows up by the start of a key,
    and {!Row_estimate} to guess how many rows each lookup finds. *)

open Dovetail_core

val find_table_keyed_by :
  find_table_kind:(string -> Relation.kind option) ->
  Physical.t ->
  Row.attribute_reference list ->
  string option
(** [find_table_keyed_by ~find_table_kind plan references] is the name of a
    table that [plan] reads, whose whole key is among the attributes that
    [references] name in [plan]'s rows. A table that's read twice, under two
    names, counts as two: half of the key from each isn't a key.

    It sees through joins, renames and filters. It doesn't see through a
    projection, which could have renamed the attributes, so it returns [None]
    then, as it does if there's no such table. *)
