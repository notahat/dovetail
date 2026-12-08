(** The physical [Full_scan] operator.

    Streams every row of a base table by opening a storage cursor and handing
    the consumer a relation backed by it. Out of scope: any filtering or
    projection — those are their own operators layered on top. *)

open Dovetail_core

val evaluate :
  [> `Read ] Eval_context.t ->
  table_name:string ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate context ~table_name continue] opens a cursor over [table_name] for
    the duration of [continue] and hands it a [Term.Relation_value] whose rows
    are pulled lazily from the live cursor. Each row pulled is added to the
    context's work counts. *)
