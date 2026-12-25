open Dovetail_core

(* A relation kind with an unqualified string attribute for each of [names], and
   no key. *)
let string_attributes names : Relation.kind =
  {
    row_kind =
      List.map
        (fun name : Row.attribute -> { name; kind = String; qualifier = None })
        names;
    refinements = [];
  }

let create_table = string_attributes [ "created" ]
let create_index = string_attributes [ "table"; "attribute" ]
let drop_table = string_attributes [ "dropped" ]
let tables = string_attributes [ "name" ]
