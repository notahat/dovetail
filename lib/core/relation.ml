type refinement = Key of Row.attribute_reference list
type kind = { row_kind : Row.kind; refinements : refinement list }

type 'tag t = {
  kind : kind;
  value : Row.value Seq.t;
}
  constraint 'tag = [< `Set | `Bag ]

let key_references (kind : kind) =
  List.find_map (function Key keys -> Some keys) kind.refinements
  |> Option.value ~default:[]

let key_names kind =
  List.map
    (fun (reference : Row.attribute_reference) -> reference.name)
    (key_references kind)

(* [refinement] with the qualifier of every attribute it names replaced by
   [qualifier]. *)
let requalify_refinement ~qualifier (Key references) =
  Key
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
let find_key_attribute (row_kind : Row.kind) reference =
  let rec find position = function
    | [] ->
        (* A kind's key only names the kind's own attributes. *)
        assert false
    | attribute :: _ when Row.reference_of_attribute attribute = reference ->
        (position, attribute)
    | _ :: rest -> find (position + 1) rest
  in
  find 0 row_kind

let key_attributes (kind : kind) =
  List.map (find_key_attribute kind.row_kind) (key_references kind)

let split_row (kind : kind) row =
  let expected_length = List.length kind.row_kind in
  if Array.length row <> expected_length then
    invalid_arg
      (Printf.sprintf
         "Relation.split_row: row has %d value(s) but kind declares %d \
          attribute(s)"
         (Array.length row) expected_length);
  let key_positions = List.map fst (key_attributes kind) in
  let key_values = List.map (fun position -> row.(position)) key_positions in
  let non_key_values =
    Array.to_list row
    |> List.filteri (fun position _value ->
        not (List.mem position key_positions))
  in
  (key_values, non_key_values)

let assemble_row (kind : kind) ~key_values ~non_key_values =
  let key_positions = List.map fst (key_attributes kind) in
  let expected_key_count = List.length key_positions in
  if List.length key_values <> expected_key_count then
    invalid_arg
      (Printf.sprintf "Relation.assemble_row: expected %d key value(s), got %d"
         expected_key_count (List.length key_values));
  let expected_non_key_count = List.length kind.row_kind - expected_key_count in
  if List.length non_key_values <> expected_non_key_count then
    invalid_arg
      (Printf.sprintf
         "Relation.assemble_row: expected %d non-key value(s), got %d"
         expected_non_key_count
         (List.length non_key_values));
  let key_values_by_position = List.combine key_positions key_values in
  let attribute_count = List.length kind.row_kind in
  (* The values from [position] on, taking each non-key one in turn from
     [non_key_values]. *)
  let rec values_from position non_key_values =
    if position = attribute_count then []
    else
      match
        (List.assoc_opt position key_values_by_position, non_key_values)
      with
      | Some value, _ -> value :: values_from (position + 1) non_key_values
      | None, value :: rest -> value :: values_from (position + 1) rest
      (* The length check above gives one value per non-key attribute. *)
      | None, [] -> assert false
  in
  Array.of_list (values_from 0 non_key_values)
