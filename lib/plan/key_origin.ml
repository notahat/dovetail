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

(* The inner of a [Lookup_join] as a plan that reads all of it. *)
let scan_inner ~inner_table_name ~inner_qualifier : Physical.t =
  let scan : Physical.t = Full_scan { table_name = inner_table_name } in
  match inner_qualifier with
  | None -> scan
  | Some qualifier -> Requalify { input = scan; qualifier }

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
  | Lookup_join { outer; inner_table_name; inner_qualifier; _ } ->
      find_in_either outer (scan_inner ~inner_table_name ~inner_qualifier)
  | Project _ | Insert _ | Relation_literal _ | Row_literal _ | Create_table _
  | Create_index _ | Drop_table _ | Tables | Expression _
  | Relation_type_literal _ | Row_type_literal _ | Type_of _ ->
      None

(* The attributes that a [Lookup_join] matches rows on: the outer's, and then the
   inner's that each equals. *)
let lookup_references (lookup : Physical.lookup) =
  let inner_reference name : Row.attribute_reference =
    { qualifier = None; name }
  in
  match lookup with
  | By_key key ->
      (List.map snd key, List.map (fun (name, _) -> inner_reference name) key)
  | By_index { attribute_name; outer_reference } ->
      ([ outer_reference ], [ inner_reference attribute_name ])

let rec is_key_of_rows ~find_table (plan : Physical.t) references =
  let is_key_of_rows = is_key_of_rows ~find_table in
  (* Each row of one side has at most one match if the join matches it with a key
     of the other side's rows, so the join doesn't repeat it. *)
  let is_key_of_join (left, left_references) (right, right_references) =
    (is_key_of_rows left references && is_key_of_rows right right_references)
    || (is_key_of_rows right references && is_key_of_rows left left_references)
  in
  match plan with
  | Full_scan _ | Key_range_scan _ | Key_lookup _ | Index_scan _ ->
      Option.is_some (find_table_keyed_by ~find_table plan references)
  | Filter { input; predicate = _ } -> is_key_of_rows input references
  | Requalify { input; qualifier } ->
      is_key_of_rows input (undo_rename ~qualifier references)
  | Hash_join { left; right; left_join_reference; right_join_reference; _ } ->
      is_key_of_join
        (left, [ left_join_reference ])
        (right, [ right_join_reference ])
  | Lookup_join { outer; inner_table_name; inner_qualifier; lookup; _ } ->
      let outer_references, inner_references = lookup_references lookup in
      is_key_of_join (outer, outer_references)
        (scan_inner ~inner_table_name ~inner_qualifier, inner_references)
  | Cross_product _ | Nested_loop_join _ | Project _ | Insert _
  | Relation_literal _ | Row_literal _ | Create_table _ | Create_index _
  | Drop_table _ | Tables | Expression _ | Relation_type_literal _
  | Row_type_literal _ | Type_of _ ->
      false
