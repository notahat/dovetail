open Dovetail_core

(* A relation kind with one unqualified, unkeyed attribute. *)
let single_attribute name kind : Relation.kind =
  { row_kind = [ { name; kind; qualifier = None } ]; refinements = [] }

let insert = single_attribute "insert_count" Scalar.Int64
let create_table = single_attribute "created" Scalar.String
let drop_table = single_attribute "dropped" Scalar.String
let tables = single_attribute "name" Scalar.String
