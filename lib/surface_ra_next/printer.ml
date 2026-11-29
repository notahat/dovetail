module Scalar = Dovetail_core.Scalar
module Row = Dovetail_core.Row
module Relation = Dovetail_core.Relation
module Term = Dovetail_core.Term

(* [text] as a string literal: in double quotes, with a backslash before each
   double quote or backslash inside it. *)
let string_literal text =
  let buffer = Buffer.create (String.length text + 2) in
  Buffer.add_char buffer '"';
  String.iter
    (fun character ->
      if character = '"' || character = '\\' then Buffer.add_char buffer '\\';
      Buffer.add_char buffer character)
    text;
  Buffer.add_char buffer '"';
  Buffer.contents buffer

let scalar_literal : Scalar.value -> string = function
  | Int64 number -> Int64.to_string number
  | Bool value -> Bool.to_string value
  | String text -> string_literal text

(* [field]'s name as it prints in a heading of [row_kind]: bare, unless
   another field shares its bare name. *)
let attribute_name row_kind (field : Row.field) =
  let fields_with_the_name =
    List.filter
      (fun (other : Row.field) -> String.equal other.name field.name)
      row_kind
  in
  if List.length fields_with_the_name > 1 then Row.format_field_name field
  else field.name

(* The heading of a relation of [kind], in braces, with each attribute's type
   when [is_typed]. *)
let heading ~is_typed (kind : Relation.kind) =
  (* TODO(composite-pk): every attribute of a composite key is marked, which
     reads as several keys. The design has no syntax for a composite key. *)
  let key = Relation.primary_key_names kind in
  let entry (field : Row.field) =
    let name = attribute_name kind.row_kind field in
    let typed =
      if is_typed then name ^ ": " ^ Scalar.kind_to_string field.kind else name
    in
    if List.mem field.name key then typed ^ " key" else typed
  in
  "{" ^ String.concat ", " (List.map entry kind.row_kind) ^ "}"

let row_literal row =
  "(" ^ String.concat ", " (Array.to_list (Array.map scalar_literal row)) ^ ")"

(* [relation] as a positional relation literal, one row per line. An empty
   relation has no rows to show its types, so its heading gives them. *)
let relation_literal (relation : _ Relation.t) =
  match List.of_seq relation.value with
  | [] -> heading ~is_typed:true relation.kind ^ "[]"
  | rows ->
      let row_lines = List.map (fun row -> "  " ^ row_literal row) rows in
      heading ~is_typed:false relation.kind
      ^ "[\n"
      ^ String.concat ",\n" row_lines
      ^ "\n]"

let format formatter (term : _ Term.t) =
  match term with
  | Relation_value relation ->
      Format.pp_print_string formatter (relation_literal relation)
  | _ -> Term.format formatter term
