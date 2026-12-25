(** Choosing a table's access path: the way its rows are read. That's through
    its key or an index where possible, instead of in full.

    A restrict over a table often says something about its attributes that saves
    reading every row. This module uses the first of these that it finds:

    - a literal for every attribute of the key: there's at most one row to look
      up;
    - literals for the first attributes of the key: the rows are next to each
      other in key order, so the rest of the table can be skipped;
    - a literal for an attribute that has an index: the index says which rows
      have it;
    - only limits on the first attribute of the key, as in [id > 100]: the rows
      are again next to each other, but there are likely to be more of them.

    It uses an index whenever it can, without asking how many rows have the
    value. Reading a row through an index takes longer than reading it in a
    scan, so an index only pays when it finds less than about a third of the
    table. But at worst it takes about three times as long as a full scan, and
    at best it saves nearly all of one.

    It works on physical plans that read a table in full: a [Full_scan], or a
    [Requalify] over one if the table is renamed. In a renamed table's restrict,
    a name for an attribute must be bare or have the new qualifier. In a
    subquery, the table's own name can mean an enclosing row.

    {!Translate} uses it for restricts, and {!Join_choice} for the sides of
    joins. *)

open Dovetail_core

type keyed_scan = {
  table_name : string;
  new_qualifier : string option;  (** The table's new name, if it's renamed. *)
  key_names : string list;
      (** The names of the key's attributes, in declared order. There's always
          at least one. *)
}
(** A full scan of a table whose rows can be looked up by key. *)

val keyed_scan :
  find_table_kind:(string -> Relation.kind option) ->
  Physical.t ->
  keyed_scan option
(** [keyed_scan ~find_table_kind plan] is [plan] as a keyed scan, if it's a full
    scan, renamed or not, of a table that [find_table_kind] knows. *)

val use_key_lookup :
  find_table_kind:(string -> Relation.kind option) ->
  Physical.t ->
  'plan Expression.t ->
  (Physical.t * 'plan Expression.t list) option
(** [use_key_lookup ~find_table_kind input predicate] is a [Key_lookup] for the
    row of [input] that [predicate] asks for, with the conjuncts of [predicate]
    that the caller must still check. A renamed table's lookup is wrapped in a
    [Requalify].

    Returns [None] unless [input] is a keyed scan, and [predicate] has an
    equality between each of the key's attributes and a literal, in any order.
    With two equalities for one attribute, the lookup uses the first, and the
    other is left to check. That's correct even when the two disagree. *)

val narrow_scan :
  find_table:(string -> Table_summary.t option) -> Physical.t -> Physical.t
(** [narrow_scan ~find_table plan] is [plan] reading only some of its table's
    rows, through its key or an index, if [plan] is a [Filter] over a keyed scan
    that allows it. Any other [plan] is given back as it is. The conjuncts that
    the narrower scan doesn't use stay in a [Filter] above it.

    A [Key_range_scan] uses equalities with literals for the first few
    attributes of the key, in declared order, and then at most one lower and one
    upper limit on the next. Of several limits on the same side, it uses the
    first written, even if another is tighter.

    An [Index_scan] uses one equality with a literal. If several attributes with
    an index have one, it uses the first written.

    This doesn't make a [Key_lookup], which {!use_key_lookup} does.

    A side of a join must not go through this until the join is chosen, or it
    couldn't be the side that rows are looked up in. *)
