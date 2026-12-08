open Dovetail_core
open Typecheck_error

(* Walk one row of a [Relation_literal], pairing each cell's value with the
   declared kind's attribute at the same position and emitting one error per
   cell whose value doesn't fit the attribute's kind: a
   [Relation_literal_unexpected_none] for a [none], or a
   [Relation_literal_kind_mismatch] for a value of another kind.
   [row_index] is quoted into each error so the user can locate the offending
   row in source order.

   Precondition: [row] has the same length as [row_kind]. Lower's
   alignment step has already established this; a length mismatch here
   would be an internal invariant violation. *)
let check_relation_literal_row ~row_index ~(row_kind : Row.kind)
    (row : Scalar.value list) : Typecheck_error.t list =
  List.combine row_kind row
  |> List.filter_map (fun ((attribute : Row.attribute), value) ->
      if Scalar.fits ~expected:attribute.kind value then None
      else if value = Scalar.None then
        Some
          (Relation_literal_unexpected_none
             { row_index; column = attribute.name; expected = attribute.kind })
      else
        let actual_kind = Scalar.kind_of value in
        Some
          (Relation_literal_kind_mismatch
             {
               row_index;
               column = attribute.name;
               expected = attribute.kind;
               actual = actual_kind;
             }))

(* Walk every row of a [Relation_literal] in source order, accumulating
   per-cell kind mismatches across all rows. *)
let check_relation_literal_cells ~(kind : Relation.kind)
    ~(rows : Scalar.value list list) : Typecheck_error.t list =
  List.concat
    (List.mapi
       (fun row_index row ->
         check_relation_literal_row ~row_index ~row_kind:kind.row_kind row)
       rows)

(* Errors in a [Relation_literal]'s key: each key column that isn't a
   declared column, or else one error per key value that more than one row
   has, in order of first repeat. A literal with no key has no key errors.

   Precondition: every row has one value per declared column, as Lower
   guarantees. *)
let check_relation_literal_key ~(kind : Relation.kind)
    ~(rows : Scalar.value list list) : Typecheck_error.t list =
  let columns = List.map Row.reference_of_attribute kind.row_kind in
  let key_columns = Relation.primary_key_references kind in
  let unknown_key_columns =
    List.filter (fun column -> not (List.mem column columns)) key_columns
  in
  let key_of row =
    let column_values = List.combine columns row in
    List.map
      (fun column -> (column, List.assoc column column_values))
      key_columns
  in
  match (key_columns, unknown_key_columns) with
  | [], _ -> []
  | _, [] ->
      let repeated_keys =
        Repeats.remove (Repeats.find (List.map key_of rows))
      in
      List.map (fun key -> Relation_literal_repeated_key { key }) repeated_keys
  | _, unknown ->
      List.map
        (fun column ->
          Relation_literal_unknown_key_column
            { column = Row.format_attribute_reference column })
        unknown

let check_relation_literal ~kind ~rows =
  check_relation_literal_cells ~kind ~rows
  @ check_relation_literal_key ~kind ~rows

(* Check that storage can key a table of [kind]: by a single [Int64] column,
   which can't be optional.
   A key column named twice counts once, since that is reported as a
   duplicate. An unknown key column is reported elsewhere, so its kind isn't
   checked here. *)
let check_key_storable ~table_name (kind : Relation.kind) :
    Typecheck_error.t list =
  let columns = Repeats.remove (Relation.primary_key_references kind) in
  match columns with
  | [] -> []
  | [ column ] -> (
      match
        List.find_opt
          (fun attribute -> Row.reference_of_attribute attribute = column)
          kind.row_kind
      with
      | None | Some { kind = Int64; _ } -> []
      | Some ({ kind = Optional _; _ } as attribute) ->
          [
            Create_table_optional_key
              {
                table_name;
                column = Row.format_attribute_reference column;
                kind = attribute.kind;
              };
          ]
      | Some attribute ->
          [
            Create_table_unsupported_key_kind
              {
                table_name;
                column = Row.format_attribute_reference column;
                kind = attribute.kind;
              };
          ])
  | columns ->
      (* TODO(composite-pk): accept a composite key once storage can hold
         one. *)
      [
        Create_table_composite_key
          {
            table_name;
            columns = List.map Row.format_attribute_reference columns;
          };
      ]

let check_new_table_kind ~table_name (kind : Relation.kind) :
    Typecheck_error.t list =
  let columns = List.map Row.reference_of_attribute kind.row_kind in
  let no_attributes_errors =
    if columns = [] then [ Create_table_no_attributes { table_name } ] else []
  in
  let repeated_column_errors =
    List.map
      (fun column -> Create_table_repeated_column { table_name; column })
      (Row.repeated_bare_names kind.row_kind)
  in
  let primary_key = Relation.primary_key_references kind in
  let no_key_errors =
    if primary_key = [] then [ Create_table_no_key { table_name } ] else []
  in
  (* Skip the PK-membership check when the attribute list is empty: every PK
     column would trivially be "unknown", which is just noise atop the
     no-attributes error. *)
  let primary_key_unknown_errors =
    if columns = [] then []
    else
      List.filter_map
        (fun column ->
          if List.mem column columns then None
          else
            Some
              (Create_table_unknown_key_column
                 { table_name; column = Row.format_attribute_reference column }))
        primary_key
  in
  let primary_key_duplicate_errors =
    List.map
      (fun column ->
        Create_table_repeated_key_column
          { table_name; column = Row.format_attribute_reference column })
      (Repeats.find primary_key)
  in
  no_attributes_errors @ repeated_column_errors @ no_key_errors
  @ primary_key_unknown_errors @ primary_key_duplicate_errors
  @ check_key_storable ~table_name kind
