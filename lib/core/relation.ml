type refinement = Primary_key of string list
type kind = { row_kind : Row.kind; refinements : refinement list }

type 'tag t = {
  kind : kind;
  value : Row.value Seq.t;
}
  constraint 'tag = [< `Set | `Bag ]

(* Extract the primary-key column names from a kind's refinements. Returns
   the empty list when no [Primary_key] refinement is present. *)
let primary_key_names (kind : kind) =
  List.find_map (function Primary_key keys -> Some keys) kind.refinements
  |> Option.value ~default:[]

let requalify_kind ~qualifier (kind : kind) =
  Result.map
    (fun row_kind -> { kind with row_kind })
    (Row.requalify_kind ~qualifier kind.row_kind)

(* The field of [row_kind] named [primary_key_name], with its zero-based
   position. *)
let find_primary_key_field (row_kind : Row.kind) primary_key_name =
  let rec find position = function
    | [] ->
        (* Typecheck rejects a key that names a missing field. *)
        assert false
    | (field : Row.field) :: _ when field.name = primary_key_name ->
        (position, field)
    | _ :: rest -> find (position + 1) rest
  in
  find 0 row_kind

let primary_key_fields (kind : kind) =
  List.map (find_primary_key_field kind.row_kind) (primary_key_names kind)

let split_row (kind : kind) row =
  let expected_length = List.length kind.row_kind in
  if Array.length row <> expected_length then
    invalid_arg
      (Printf.sprintf
         "Relation.split_row: row has %d value(s) but kind declares %d field(s)"
         (Array.length row) expected_length);
  let primary_key_positions = List.map fst (primary_key_fields kind) in
  let primary_key_values =
    List.map (fun position -> row.(position)) primary_key_positions
  in
  let non_primary_key_values =
    Array.to_list row
    |> List.filteri (fun position _value ->
        not (List.mem position primary_key_positions))
  in
  (primary_key_values, non_primary_key_values)

let assemble_row (kind : kind) ~primary_key_values ~non_primary_key_values =
  let primary_key_positions = List.map fst (primary_key_fields kind) in
  let expected_primary_key_count = List.length primary_key_positions in
  if List.length primary_key_values <> expected_primary_key_count then
    invalid_arg
      (Printf.sprintf
         "Relation.assemble_row: expected %d primary-key value(s), got %d"
         expected_primary_key_count
         (List.length primary_key_values));
  let expected_non_primary_key_count =
    List.length kind.row_kind - expected_primary_key_count
  in
  if List.length non_primary_key_values <> expected_non_primary_key_count then
    invalid_arg
      (Printf.sprintf
         "Relation.assemble_row: expected %d non-primary-key value(s), got %d"
         expected_non_primary_key_count
         (List.length non_primary_key_values));
  let non_primary_key_remaining = ref non_primary_key_values in
  let take_non_primary_key () =
    match !non_primary_key_remaining with
    (* The length check above guarantees one value per non-PK field, so the
       list cannot be exhausted before [value_at] stops asking. *)
    | [] -> assert false
    | head :: rest ->
        non_primary_key_remaining := rest;
        head
  in
  let primary_key_values_by_position =
    List.combine primary_key_positions primary_key_values
  in
  let value_at position =
    match List.assoc_opt position primary_key_values_by_position with
    | Some value -> value
    | None -> take_non_primary_key ()
  in
  Array.init (List.length kind.row_kind) value_at
