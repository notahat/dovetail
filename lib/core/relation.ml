type refinement = Primary_key of Row.attribute_reference list
type kind = { row_kind : Row.kind; refinements : refinement list }

type 'tag t = {
  kind : kind;
  value : Row.value Seq.t;
}
  constraint 'tag = [< `Set | `Bag ]

let primary_key_references (kind : kind) =
  List.find_map (function Primary_key keys -> Some keys) kind.refinements
  |> Option.value ~default:[]

(* [refinement] with the qualifier of every attribute it names replaced by
   [qualifier]. *)
let requalify_refinement ~qualifier (Primary_key references) =
  Primary_key
    (List.map
       (fun (reference : Row.attribute_reference) ->
         { reference with qualifier = Some qualifier })
       references)

let requalify_kind ~qualifier (kind : kind) =
  Result.map
    (fun row_kind ->
      {
        row_kind;
        refinements =
          List.map (requalify_refinement ~qualifier) kind.refinements;
      })
    (Row.requalify_kind ~qualifier kind.row_kind)

let concatenated_kind left_row_kind right_row_kind =
  { row_kind = left_row_kind @ right_row_kind; refinements = [] }

(* The attribute of [row_kind] that [reference] names exactly, with its
   zero-based position. *)
let find_primary_key_attribute (row_kind : Row.kind) reference =
  let rec find position = function
    | [] ->
        (* Typecheck rejects a key that names a missing attribute. *)
        assert false
    | attribute :: _ when Row.reference_of_attribute attribute = reference ->
        (position, attribute)
    | _ :: rest -> find (position + 1) rest
  in
  find 0 row_kind

let primary_key_fields (kind : kind) =
  List.map
    (find_primary_key_attribute kind.row_kind)
    (primary_key_references kind)

let split_row (kind : kind) row =
  let expected_length = List.length kind.row_kind in
  if Array.length row <> expected_length then
    invalid_arg
      (Printf.sprintf
         "Relation.split_row: row has %d value(s) but kind declares %d \
          attribute(s)"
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
  let primary_key_values_by_position =
    List.combine primary_key_positions primary_key_values
  in
  let attribute_count = List.length kind.row_kind in
  (* The values from [position] on, taking each non-key one in turn from
     [non_primary_key_values]. *)
  let rec values_from position non_primary_key_values =
    if position = attribute_count then []
    else
      match
        ( List.assoc_opt position primary_key_values_by_position,
          non_primary_key_values )
      with
      | Some value, _ ->
          value :: values_from (position + 1) non_primary_key_values
      | None, value :: rest -> value :: values_from (position + 1) rest
      (* The length check above gives one value per non-key attribute. *)
      | None, [] -> assert false
  in
  Array.of_list (values_from 0 non_primary_key_values)
