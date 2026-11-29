module Row = Dovetail_core.Row
module Relation = Dovetail_core.Relation

type item = { attribute : Row.column_reference; new_name : string option }
type t = item list

let of_references references =
  List.map (fun attribute -> { attribute; new_name = None }) references

let references projection = List.map (fun item -> item.attribute) projection

(* Look up [reference] in [input_row_kind] and return its (position, field).
   Pre: [Plan.Typecheck] has validated [reference] -- the lookup never
   reaches the [Error] arm. *)
let resolve_column input_row_kind reference =
  match Row.find_field input_row_kind reference with
  | Ok result -> result
  | Error _ -> assert false

let format formatter columns =
  let rendered =
    columns |> references
    |> List.map Row.format_column_reference
    |> String.concat ", "
  in
  Format.pp_print_string formatter rendered

(* The input's key refinements that survive a projection to
   [projected_row_kind]: a key survives when every one of its attributes is
   projected. *)
let surviving_refinements (input_kind : Relation.kind) projected_row_kind =
  let is_projected name =
    List.exists
      (fun (field : Row.field) -> field.name = name)
      projected_row_kind
  in
  List.filter
    (fun (Relation.Primary_key names) -> List.for_all is_projected names)
    input_kind.refinements

let resolve (input_kind : Relation.kind) columns =
  let resolved =
    List.map
      (fun reference -> resolve_column input_kind.row_kind reference)
      (references columns)
  in
  let projected_row_kind =
    List.map (fun (_position, field) -> field) resolved
  in
  let positions = Array.of_list (List.map fst resolved) in
  let projected_kind : Relation.kind =
    {
      row_kind = projected_row_kind;
      refinements = surviving_refinements input_kind projected_row_kind;
    }
  in
  let project_row (row : Row.value) : Row.value =
    Array.map (fun position -> row.(position)) positions
  in
  (projected_kind, project_row)
