(** The physical [IndexLookup] operator.

    Probes a table's storage by a single primary-key value, yielding the one
    matching row or none. Out of scope: range scans and multi-key lookups. *)

open Dovetail_core

val evaluate :
  [> `Read ] Eval_context.t ->
  table_name:string ->
  key:int64 ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate context ~table_name ~key continue] looks [key] up in [table_name],
    adding the lookup to the context's work counts, and hands [continue] a
    [Term.Relation_value] whose [value] seq has one element (the row) or zero
    (no row at that key). The seq is a plain OCaml seq, not a live cursor, so it
    stays valid after [continue] returns. *)
