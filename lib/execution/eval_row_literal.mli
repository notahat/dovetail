(** The physical [Row_literal] operator.

    Materialises a single row from a list of named values, deriving its kind
    from the values' scalar kinds with {!Row.kind_of_fields}. Out of scope:
    multi-row literals — those are [Relation_literal]. *)

module Row = Dovetail_core.Row
module Scalar = Dovetail_core.Scalar
module Term = Dovetail_core.Term

val evaluate :
  (Row.column_reference * Scalar.value) list -> (_ Term.t -> 'a) -> 'a
(** [evaluate fields continue] hands [continue] a [Term.Row_value] whose kind is
    derived eagerly from the values' scalar kinds. No storage is touched. *)
