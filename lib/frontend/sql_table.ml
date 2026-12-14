open Dovetail_core

(* Render a single cell as bare display text: digits for Int64, the unquoted
   string for String, the lowercase keyword for Bool, hex digits and
   hyphens for Uuid, and nothing for a
   missing value, as psql shows a null. Diverges from
   Scalar.format, which quotes strings for round-tripping. *)
let cell_text (value : Scalar.value) =
  match value with
  | Scalar.Int64 number -> Int64.to_string number
  | Scalar.String text -> text
  | Scalar.Bool boolean -> if boolean then "true" else "false"
  | Scalar.Uuid uuid -> Uuidm.to_string uuid
  | Scalar.None -> ""

(* Pad [text] to [width] for a cell of the given attribute's kind: Int64,
   present or optional, right-aligns, and the rest left-align. *)
let align (attribute : Row.attribute) width text =
  let padding = String.make (width - Text.display_width text) ' ' in
  match attribute.kind with
  | Scalar.Int64 | Scalar.Optional Scalar.Int64 -> padding ^ text
  | Scalar.String | Scalar.Bool | Scalar.Uuid | Scalar.Optional _ ->
      text ^ padding

(* Centre [text] within [width], with any odd extra space on the right,
   matching psql's header placement. *)
let center width text =
  let total_padding = width - Text.display_width text in
  let left = total_padding / 2 in
  String.make left ' ' ^ text ^ String.make (total_padding - left) ' '

(* Surround a column piece with the single-space cell padding and join columns
   with the [|] separator. *)
let join_cells pieces =
  String.concat "|" (List.map (fun piece -> " " ^ piece ^ " ") pieces)

(* Per-column layout: the attribute, its position in the row, and its display
   width, the wider of the bare header name and the widest rendered cell. *)
let column_layout row_kind rows =
  List.mapi
    (fun index (attribute : Row.attribute) ->
      let width =
        List.fold_left
          (fun widest row ->
            max widest (Text.display_width (cell_text row.(index))))
          (Text.display_width attribute.name)
          rows
      in
      (index, attribute, width))
    row_kind

(* The header line: each column's bare name, centred in its width. *)
let render_header layout =
  join_cells
    (List.map
       (fun (_, (attribute : Row.attribute), width) ->
         center width attribute.name)
       layout)

(* The dashed line under the header, with [+] where the column separators
   fall. *)
let render_rule layout =
  String.concat "+"
    (List.map (fun (_, _, width) -> String.make (width + 2) '-') layout)

(* One data line: each cell aligned within its column's width. *)
let render_row layout row =
  join_cells
    (List.map
       (fun (index, attribute, width) ->
         align attribute width (cell_text row.(index)))
       layout)

(* The row-count line psql ends a result with, singular for one row. *)
let render_footer row_count =
  if row_count = 1 then "(1 row)" else Printf.sprintf "(%d rows)" row_count

let format formatter relation =
  let row_kind = relation.Relation.kind.row_kind in
  let rows = List.of_seq relation.Relation.value in
  let layout = column_layout row_kind rows in
  let lines =
    render_header layout :: render_rule layout
    :: List.map (render_row layout) rows
    @ [ render_footer (List.length rows) ]
  in
  Format.pp_print_string formatter (String.concat "\n" lines)
