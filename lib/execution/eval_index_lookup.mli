(** The physical [IndexLookup] operator.

    Probes a table's storage by a single primary-key value, yielding the one
    matching row or none. Out of scope: range scans and multi-key lookups. *)

module Storage := Dovetail_storage
open Dovetail_core

val evaluate :
  work_counts:Work_counts.t ->
  Storage.Engine.environment ->
  [> `Read ] Storage.Engine.transaction ->
  table:string ->
  key:int64 ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate ~work_counts environment transaction ~table ~key continue] looks
    [key] up in [table], adding the lookup to [work_counts], and hands
    [continue] a [Term.Relation_value] whose [value] seq has one element (the
    row) or zero (no row at that key). The seq is a plain OCaml seq, not a live
    cursor, so it stays valid after [continue] returns. *)
