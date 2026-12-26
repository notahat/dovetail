(** Choosing a table's access path: the way its rows are read. That's through
    its key or an index where possible, instead of in full.

    A restrict over a table often says something about its attributes that saves
    reading every row. This module uses the first of these that it finds:

    - a literal for every attribute of the key: there's at most one row to look
      up;
    - literals for the first attributes of the key, or limits on the first, as
      in [id > 100], or both: the rows are next to each other in key order, so
      the rest of the table can be skipped;
    - a literal for an attribute that has an index: the index says which rows
      have it.

    Nothing says how many rows have a value, so an index could find most of the
    table. Reading a row through an index takes longer than reading it in a
    scan, so an index only pays when it finds less than about a third of the
    table, and at worst takes about three times as long as a full scan. That's
    why the key comes first. An index then only ever replaces a full scan, so
    adding one can't make a restrict much slower. If it could replace a range of
    the key with a few rows in it, there would be no limit to how much slower.
    The cost is that [id > 5 and customer_id = 7] reads most of the table, even
    with an index on [customer_id].

    It works on physical plans that read a table in full: a [Full_scan], or a
    [Requalify] over one if the table is renamed. In a renamed table's restrict,
    a name for an attribute must be bare or have the new qualifier. In a
    subquery, the table's own name can mean an enclosing row.

    {!Translate} uses it for restricts, and {!Join_choice} for the sides of
    joins. *)

open Dovetail_core

type replaceable_scan = {
  table_name : string;
  new_qualifier : string option;  (** The table's new name, if it's renamed. *)
  indexes : Index.t list;
      (** The table's indexes, its key's first. There's always at least one. *)
}
(** A full scan of a table, with the indexes that could find some of its rows
    without reading the rest. *)

val replaceable_scan :
  find_table:(string -> Table_summary.t option) ->
  Physical.t ->
  replaceable_scan option
(** [replaceable_scan ~find_table plan] is [plan] as a replaceable scan, if it's
    a full scan, renamed or not, of a table that [find_table] knows. *)

val match_start_of_index :
  try_equality:(string -> 'plan Expression.t -> 'value option) ->
  Index.t ->
  'plan Expression.t list ->
  (string * 'value) list * 'plan Expression.t list
(** [match_start_of_index ~try_equality index conjuncts] pairs as many of
    [index]'s attributes as possible, from the first, with the values that
    [conjuncts] say they equal, and gives the conjuncts that are left. It stops
    at the first attribute with no equality, because an index can't find rows by
    the attributes after that. With several equalities for one attribute, it
    uses the first written.

    [try_equality name conjunct] gives the value if [conjunct] is an equality
    for the attribute [name]. For a restrict that's a literal, and for a join
    it's an attribute of the other side. *)

val use_key_lookup :
  find_table:(string -> Table_summary.t option) ->
  Physical.t ->
  'plan Expression.t ->
  (Physical.t * 'plan Expression.t list) option
(** [use_key_lookup ~find_table input predicate] is a [Key_lookup] for the row
    of [input] that [predicate] asks for, with the conjuncts of [predicate] that
    the caller must still check. A renamed table's lookup is wrapped in a
    [Requalify].

    Returns [None] unless [input] is a replaceable scan, and [predicate] has an
    equality between each of the key's attributes and a literal, in any order.
    With two equalities for one attribute, the lookup uses the first, and the
    other is left to check. That's correct even when the two disagree. *)

val narrow_scan :
  find_table:(string -> Table_summary.t option) -> Physical.t -> Physical.t
(** [narrow_scan ~find_table plan] is [plan] reading only some of its table's
    rows, through its key or an index, if [plan] is a [Filter] over a
    replaceable scan that allows it. Any other [plan] is given back as it is.
    The conjuncts that the narrower scan doesn't use stay in a [Filter] above
    it.

    The [Index_scan] this makes uses equalities with literals for the first few
    attributes of an index, in order. If the index can find limits, it then uses
    at most one lower and one upper limit on the next. Of several limits on the
    same side, it uses the first written, even if another is tighter. If several
    indexes could be used, it uses the key's, or else the one made first.

    This doesn't make a [Key_lookup], which {!use_key_lookup} does.

    A side of a join must not go through this until the join is chosen, or it
    couldn't be the side that rows are looked up in. *)
