(** The physical [Tables] operator.

    Lists the database's tables as a one-attribute relation of table names, read
    from the catalog under the active transaction. Out of scope: any attribute
    other than the table name. *)

open Dovetail_core

val evaluate : [> `Read ] Eval_context.t -> ([ `Set | `Bag ] Term.t -> 'a) -> 'a
(** [evaluate context continue] hands [continue] a relation of kind
    [(name : string)] with one row per table, in byte order of their names. *)
