(** The physical [Create_index] operator.

    Makes an index on an attribute of a stored table. Storage fills it from the
    table's rows, and keeps it up to date from then on. *)

open Dovetail_core

val evaluate :
  [ `Read | `Write ] Eval_context.t ->
  table_name:string ->
  attribute_name:string ->
  ([ `Set | `Bag ] Term.t -> 'a) ->
  'a
(** [evaluate context ~table_name ~attribute_name continue] makes the index with
    [Storage.Table.create_index], then hands [continue] a one-row relation of
    the table's name and the attribute's. [Plan.Typecheck] has already rejected
    an unknown table or attribute, and an attribute that has an index. It has
    also rejected a query that uses the table elsewhere, so no operator holds a
    handle that doesn't know about the new index. *)
