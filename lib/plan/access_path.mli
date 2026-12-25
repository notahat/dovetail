(** Choosing a table's access path: the way its rows are read. That's through
    its key where possible, instead of in full.

    A restrict over a table often says something about the table's key. If it
    gives every attribute of the key a literal, there's at most one row to look
    up. If it only limits the start of the key, the rows are next to each other
    in key order, so the rest of the table can be skipped. This module
    recognises both.

    It works on physical plans that read a table in full: a [Full_scan], or a
    [Requalify] over one if the table is renamed. In a renamed table's restrict,
    a name for the key must be bare or have the new qualifier. In a subquery,
    the table's own name can mean an enclosing row.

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

val use_key_range :
  find_table_kind:(string -> Relation.kind option) -> Physical.t -> Physical.t
(** [use_key_range ~find_table_kind plan] is [plan] reading only a range of its
    table, if [plan] is a [Filter] over a keyed scan and limits the start of the
    key. Any other [plan] is given back as it is.

    The start of the key is limited by equalities with literals for its first
    few attributes, in declared order, and then at most one lower and one upper
    limit on the next. Of several limits on the same side, the range uses the
    first written, even if another is tighter. The conjuncts it doesn't use stay
    in a [Filter] above it.

    A side of a join must not go through this until the join is chosen, or it
    couldn't be the side that rows are looked up in. *)
