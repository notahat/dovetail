open Dovetail_core

(* True if [references] include every attribute of [kind]'s key. References to
   other tables' attributes are ignored. *)
let has_whole_key (kind : Relation.kind) references =
  let is_named key_name =
    List.exists
      (fun (reference : Row.attribute_reference) ->
        reference.name = key_name
        && Result.is_ok (Row.find_attribute kind.row_kind reference))
      references
  in
  match Relation.key_names kind with
  | [] -> false
  | key_names -> List.for_all is_named key_names

(* Those of [references] that name an attribute of a relation renamed to
   [qualifier], as they would be before the rename. *)
let undo_rename ~qualifier references =
  references
  |> List.filter (fun (reference : Row.attribute_reference) ->
      match reference.qualifier with
      | Some written -> written = qualifier
      | None -> true)
  |> List.map (fun (reference : Row.attribute_reference) ->
      { reference with qualifier = None })

let rec find_table_keyed_by ~find_table (plan : Physical.t) references =
  let find_table_keyed_by = find_table_keyed_by ~find_table in
  let find_in_either left right =
    match find_table_keyed_by left references with
    | Some table_name -> Some table_name
    | None -> find_table_keyed_by right references
  in
  match plan with
  | Full_scan { table_name }
  | Key_range_scan { table_name; range = _ }
  | Key_lookup { table_name; key = _ }
  | Index_scan { table_name; _ } -> (
      match (find_table table_name : Table_summary.t option) with
      | Some { declaration; _ } when has_whole_key declaration.kind references
        ->
          Some table_name
      | Some _ | None -> None)
  | Filter { input; predicate = _ } -> find_table_keyed_by input references
  | Requalify { input; qualifier } ->
      find_table_keyed_by input (undo_rename ~qualifier references)
  | Cross_product { left; right }
  | Nested_loop_join { left; right; predicate = _ }
  | Hash_join { left; right; _ } ->
      find_in_either left right
  | Key_lookup_join { outer; inner_table_name; inner_qualifier; _ } -> (
      let inner : Physical.t = Full_scan { table_name = inner_table_name } in
      match inner_qualifier with
      | None -> find_in_either outer inner
      | Some qualifier ->
          find_in_either outer (Requalify { input = inner; qualifier }))
  | Project _ | Insert _ | Relation_literal _ | Row_literal _ | Create_table _
  | Create_index _ | Drop_table _ | Tables | Expression _
  | Relation_type_literal _ | Row_type_literal _ | Type_of _ ->
      None
