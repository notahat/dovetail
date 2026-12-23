(** The physical [Key_lookup] operator.

    Probes a table's storage by one whole key, yielding the matching row or
    none. Out of scope: range scans, lookups by part of a key, and looking up
    several keys at once. *)

open Dovetail_core

val evaluate :
  [> `Read ] Eval_context.t ->
  table_name:string ->
  key_values:Scalar.value list ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate context ~table_name ~key_values continue] looks up the row of
    [table_name] whose key is [key_values], one value for each key attribute in
    declared order. It adds the lookup to the context's work counts, and hands
    [continue] a [Term.Relation_value] whose [value] seq has one element (the
    row) or zero (no row at that key). The seq is a plain OCaml seq, not a live
    cursor, so it stays valid after [continue] returns. *)
