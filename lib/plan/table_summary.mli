(** What planning knows about a stored table: how it's declared, and how many
    rows it has.

    The planning library can't see storage, so whoever plans a query gives it a
    function that finds a table's summary by name. {!Prepare} makes that
    function from the database's schema. Planning never reads a table's rows, so
    a summary says nothing about the values in them. *)

open Dovetail_core

type t = {
  declaration : Table_declaration.t;
  row_count : int Lazy.t;
      (** Counted only if it's needed, since only choosing between joins needs
          it. *)
}

val find_kind : (string -> t option) -> string -> Relation.kind option
(** [find_kind find_table table_name] is the kind of the table that [find_table]
    finds for [table_name]. It's for passing on to a function that needs only
    the kinds of tables, as {!Physical.relation_kind_of} does. *)
