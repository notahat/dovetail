open Dovetail_core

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
  | Uuid uuid -> Uuidm.to_string uuid
  | None -> "none"

(* [attribute]'s name as it prints in a heading of [row_kind]: bare, unless
   another attribute shares its bare name. *)
let attribute_name row_kind (attribute : Row.attribute) =
  if List.mem attribute.name (Row.repeated_bare_names row_kind) then
    Row.attribute_name_to_string attribute
  else attribute.name

let in_braces entries = "{" ^ String.concat ", " entries ^ "}"

(* The attributes of [row_kind] in braces, each with its type when
   [is_typed]. This is the heading of a relation literal or, with types, a
   row type.

   An optional attribute always has its type, since a relation literal
   otherwise takes each type from its rows' values, which say a value may be
   missing only when one is, and give no type when every value is. *)
let heading ~is_typed row_kind =
  let entry (attribute : Row.attribute) =
    let name = attribute_name row_kind attribute in
    match attribute.kind with
    | Optional _ -> name ^ ": " ^ Scalar.kind_to_string attribute.kind
    | _ when is_typed -> name ^ ": " ^ Scalar.kind_to_string attribute.kind
    | _ -> name
  in
  in_braces (List.map entry row_kind)

(* What follows the closing bracket of a relation of [kind]: its key, as in
   [ key {id}], or nothing if it has none. *)
let key_suffix (kind : Relation.kind) =
  match Relation.key_attributes kind with
  | [] -> ""
  | key_attributes ->
      let key_name (_, attribute) = attribute_name kind.row_kind attribute in
      " key " ^ in_braces (List.map key_name key_attributes)

let relation_type_literal (kind : Relation.kind) =
  "[" ^ heading ~is_typed:true kind.row_kind ^ "]" ^ key_suffix kind

let row_type_literal row_kind = heading ~is_typed:true row_kind

(* [row] as a row literal, naming each value's attribute. *)
let row_literal (row : Row.t) =
  let entry attribute value =
    attribute_name row.kind attribute ^ ": " ^ scalar_literal value
  in
  in_braces (List.map2 entry row.kind (Array.to_list row.value))

(* [text] followed by enough spaces to fill [width] characters. *)
let pad width text = text ^ String.make (width - Text.display_width text) ' '

(* The lines of a positional relation literal's [rows], each indented and in
   parentheses, with the columns aligned. Every value but the last in a row
   carries its comma, and is padded to the widest such value in its column,
   so padding never follows the last value. *)
let positional_row_lines ~column_count rows =
  let cells = List.map (Array.map scalar_literal) rows in
  let with_comma cell = cell ^ "," in
  let column_widths =
    Array.init column_count (fun column ->
        List.fold_left
          (fun widest row ->
            max widest (Text.display_width (with_comma row.(column))))
          0 cells)
  in
  let line row =
    let entry column cell =
      if column = column_count - 1 then cell
      else pad column_widths.(column) (with_comma cell)
    in
    "  (" ^ String.concat " " (Array.to_list (Array.mapi entry row)) ^ ")"
  in
  List.map line cells

(* [relation] as a positional relation literal, one row per line. An empty
   relation has no rows to show its types, so its heading gives them. *)
let relation_literal (relation : _ Relation.t) =
  let row_kind = relation.kind.row_kind in
  match List.of_seq relation.value with
  | [] -> heading ~is_typed:true row_kind ^ "[]" ^ key_suffix relation.kind
  | rows ->
      let row_lines =
        positional_row_lines ~column_count:(List.length row_kind) rows
      in
      heading ~is_typed:false row_kind
      ^ "[\n"
      ^ String.concat ",\n" row_lines
      ^ "\n]" ^ key_suffix relation.kind

let format formatter (term : _ Term.t) =
  let text =
    match term with
    | Relation_value relation -> relation_literal relation
    | Relation_kind kind -> relation_type_literal kind
    | Row_value row -> row_literal row
    | Row_kind row_kind -> row_type_literal row_kind
    | Scalar_value value -> scalar_literal value
    | Scalar_kind kind -> Scalar.kind_to_string kind
  in
  Format.pp_print_string formatter text
