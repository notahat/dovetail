type schema = { relation_kinds : (string * Relation.kind) list }

let find_kind schema table_name =
  List.assoc_opt table_name schema.relation_kinds
