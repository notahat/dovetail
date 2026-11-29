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

let in_braces entries = "{" ^ String.concat ", " entries ^ "}"

(* The attributes of [row_kind] in braces, each with its type when
   [is_typed], and marked [key] when its name is in [key]. This is the
   heading of a relation literal, or with types and no key, a row type.

   TODO(composite-pk): every attribute of a composite key is marked, which
   reads as several keys. The design has no syntax for a composite key. *)
let heading ~is_typed ~key row_kind =
  let entry (field : Row.field) =
    let name = attribute_name row_kind field in
    let typed =
      if is_typed then name ^ ": " ^ Scalar.kind_to_string field.kind else name
    in
    if List.mem field.name key then typed ^ " key" else typed
  in
  in_braces (List.map entry row_kind)

let relation_type_literal (kind : Relation.kind) =
  let key = Relation.primary_key_names kind in
  "[" ^ heading ~is_typed:true ~key kind.row_kind ^ "]"

let row_type_literal row_kind = heading ~is_typed:true ~key:[] row_kind

(* [row] as a row literal, naming each value's attribute. *)
let row_literal (row : Row.t) =
  let entry field value =
    attribute_name row.kind field ^ ": " ^ scalar_literal value
  in
  in_braces (List.map2 entry row.kind (Array.to_list row.value))

(* The number of characters in [text], which is UTF-8: every byte except the
   continuation bytes inside a multi-byte character. Characters that display
   double-width, as many CJK ones do, still count as one, so they won't line
   up. *)
let display_width text =
  String.fold_left
    (fun count byte ->
      if Char.code byte land 0xC0 = 0x80 then count else count + 1)
    0 text

(* [text] followed by enough spaces to fill [width] characters. *)
let pad width text = text ^ String.make (width - display_width text) ' '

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
            max widest (display_width (with_comma row.(column))))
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
  let key = Relation.primary_key_names relation.kind in
  let row_kind = relation.kind.row_kind in
  match List.of_seq relation.value with
  | [] -> heading ~is_typed:true ~key row_kind ^ "[]"
  | rows ->
      let row_lines =
        positional_row_lines ~column_count:(List.length row_kind) rows
      in
      heading ~is_typed:false ~key row_kind
      ^ "[\n"
      ^ String.concat ",\n" row_lines
      ^ "\n]"

let format formatter (term : _ Term.t) =
  let text =
    match term with
    | Relation_value relation -> relation_literal relation
    | Relation_kind kind -> relation_type_literal kind
    | Row_value row -> row_literal row
    | Row_kind row_kind -> row_type_literal row_kind
    | Scalar_value value -> scalar_literal value
    | Scalar_kind kind -> Scalar.kind_to_string kind
    | Catalog_value _ | Catalog_kind _ ->
        (* The redesigned surface has no way to reach the catalog value, which
           the [tables] value will replace. *)
        assert false
  in
  Format.pp_print_string formatter text
