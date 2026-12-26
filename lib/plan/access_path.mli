(** Choosing a table's access path: the way its rows are read. That's through
    its key or an index where possible, instead of in full.

    A restrict over a table often says something about its attributes that saves
    reading every row. A literal for every attribute of the key leaves at most
    one row to look up. Otherwise, each of the table's indexes might find some
    of the rows:

    - the key's index can use literals for the first attributes of the key, or
      limits on the first, as in [id > 100], or both;
    - an index made with [index] can use a literal for its attribute.

    If several could be used, this module picks the one that takes the fewest
    reads. Only the values in the table can say which that is, so it asks
    {!Table_summary}, which searches the indexes to find out. So
    [id > 5 and customer_id = 7] uses an index on [customer_id] if few orders
    have that customer, and the key's if few have such an [id].

    If only one could be used, it's used without asking. The key's index never
    reads more than the whole table. One made with [index] can take up to about
    twice as long as a full scan, if it finds most of the table.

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
    indexes could be used, it uses the one that takes the fewest reads. If two
    take the same, it uses the key's, or else the one made first.

    This doesn't make a [Key_lookup], which {!use_key_lookup} does.

    A side of a join must not go through this until the join is chosen, or it
    couldn't be the side that rows are looked up in. *)
