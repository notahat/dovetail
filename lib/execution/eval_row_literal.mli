(** The physical [Row_literal] operator.

    Materialises a single row from a list of named values, deriving its kind
    from the values' scalar kinds with {!Row.kind_of_attribute_values}. Out of
    scope: multi-row literals — those are [Relation_literal]. *)

open Dovetail_core

val evaluate :
  (Row.attribute_reference * Scalar.value) list -> (_ Term.t -> 'a) -> 'a
(** [evaluate attribute_values continue] hands [continue] a [Term.Row_value]
    whose kind is derived eagerly from the values' scalar kinds. No storage is
    touched. *)
