open Dovetail_core

(* A relation kind with one unqualified, unkeyed column. *)
let single_column name kind : Relation.kind =
  { row_kind = [ { name; kind; qualifier = None } ]; refinements = [] }

let insert = single_column "insert_count" Scalar.Int64
let create_table = single_column "created" Scalar.String
let drop_table = single_column "dropped" Scalar.String
let tables = single_column "name" Scalar.String
