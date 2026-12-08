open Dovetail_core

type item = { reference : Row.attribute_reference; new_name : string option }
type t = item list
type entry = Item of item | Every_attribute_of of string

let of_references references =
  List.map (fun reference -> { reference; new_name = None }) references

let entries_of_references references =
  List.map (fun item -> Item item) (of_references references)

(* The attributes of [row_kind] with [qualifier], in order. *)
let attributes_with_qualifier (row_kind : Row.kind) qualifier =
  List.filter
    (fun (attribute : Row.attribute) -> attribute.qualifier = Some qualifier)
    row_kind

let expand input_row_kind entries =
  List.concat_map
    (function
      | Item item -> [ item ]
      | Every_attribute_of qualifier ->
          of_references
            (List.map Row.reference_of_attribute
               (attributes_with_qualifier input_row_kind qualifier)))
    entries

let unmatched_qualifiers input_row_kind entries =
  List.filter_map
    (function
      | Item _ -> None
      | Every_attribute_of qualifier -> (
          match attributes_with_qualifier input_row_kind qualifier with
          | [] -> Some qualifier
          | _ :: _ -> None))
    entries

let references projection = List.map (fun item -> item.reference) projection

(* Look up [reference] in [input_row_kind] and return its (position, attribute).
   Pre: [Plan.Typecheck] has validated [reference] -- the lookup never
   reaches the [Error] arm. *)
let resolve_attribute input_row_kind reference =
  match Row.find_attribute input_row_kind reference with
  | Ok result -> result
  | Error _ -> assert false

let format_item item =
  let attribute = Row.format_attribute_reference item.reference in
  match item.new_name with
  | None -> attribute
  | Some new_name -> Printf.sprintf "%s as %s" attribute new_name

let format formatter attributes =
  let rendered = attributes |> List.map format_item |> String.concat ", " in
  Format.pp_print_string formatter rendered

let format_entry = function
  | Item item -> format_item item
  | Every_attribute_of qualifier -> qualifier ^ ".*"

let format_entries formatter entries =
  let rendered = entries |> List.map format_entry |> String.concat ", " in
  Format.pp_print_string formatter rendered

(* One projected attribute: where it comes from in the input row, the input
   attribute it comes from, and the attribute it becomes in the result. *)
type resolved_item = {
  position : int;
  input_attribute : Row.attribute;
  output_attribute : Row.attribute;
}

let resolve_item input_row_kind item =
  let position, (input_attribute : Row.attribute) =
    resolve_attribute input_row_kind item.reference
  in
  let output_attribute =
    match item.new_name with
    | None -> input_attribute
    | Some new_name -> { input_attribute with name = new_name }
  in
  { position; input_attribute; output_attribute }

(* The input's key refinements that survive the projection [resolved], with
   each key attribute under the name it has in the result. A key survives when
   every one of its attributes is projected. An attribute projected more than
   once takes the name of its first occurrence. *)
let surviving_refinements (input_kind : Relation.kind) resolved =
  let result_reference key_reference =
    List.find_map
      (fun item ->
        if Row.reference_of_attribute item.input_attribute = key_reference then
          Some (Row.reference_of_attribute item.output_attribute)
        else None)
      resolved
  in
  List.filter_map
    (fun (Relation.Primary_key references) ->
      let result_references = List.map result_reference references in
      if List.mem None result_references then None
      else
        Some (Relation.Primary_key (List.filter_map Fun.id result_references)))
    input_kind.refinements

let result_kind (input_kind : Relation.kind) attributes : Relation.kind =
  let resolved = List.map (resolve_item input_kind.row_kind) attributes in
  {
    row_kind = List.map (fun item -> item.output_attribute) resolved;
    refinements = surviving_refinements input_kind resolved;
  }

(* The positions are worked out before taking [row], so a partial application
   resolves the attributes once and each row only indexes into an array. *)
let project_row input_row_kind attributes =
  let positions =
    attributes
    |> List.map (fun item -> (resolve_item input_row_kind item).position)
    |> Array.of_list
  in
  fun (row : Row.value) : Row.value ->
    Array.map (fun position -> row.(position)) positions
