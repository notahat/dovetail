open Dovetail_core
open Typecheck_error

(* Walk one row of a [Relation_literal], pairing each cell's value with the
   declared kind's field at the same position and emitting one
   [Relation_literal_kind_mismatch] per cell whose scalar kind disagrees.
   [row_index] is quoted into each error so the user can locate the offending
   row in source order.

   Precondition: [row] has the same length as [row_kind]. Lower's
   alignment step has already established this; a length mismatch here
   would be an internal invariant violation. *)
let check_relation_literal_row ~row_index ~(row_kind : Row.kind)
    (row : Scalar.value list) : Typecheck_error.t list =
  List.mapi
    (fun column_index value ->
      let field = List.nth row_kind column_index in
      let actual_kind = Scalar.kind_of value in
      if actual_kind = field.kind then None
      else
        Some
          (Relation_literal_kind_mismatch
             {
               row_index;
               column = field.name;
               expected = field.kind;
               actual = actual_kind;
             }))
    row
  |> List.filter_map (fun result -> result)

(* Walk every row of a [Relation_literal] in source order, accumulating
   per-cell kind mismatches across all rows. *)
let check_relation_literal_cells ~(kind : Relation.kind)
    ~(rows : Scalar.value list list) : Typecheck_error.t list =
  List.concat
    (List.mapi
       (fun row_index row ->
         check_relation_literal_row ~row_index ~row_kind:kind.row_kind row)
       rows)

(* Walk [items] left-to-right and return the names that appear more than
   once, in order of second appearance. The result has one entry per
   duplicate occurrence beyond the first, mirroring the per-occurrence
   error policy used elsewhere in this module. *)
let duplicates_in_order items =
  let rec walk seen duplicates = function
    | [] -> List.rev duplicates
    | item :: rest ->
        if List.mem item seen then walk seen (item :: duplicates) rest
        else walk (item :: seen) duplicates rest
  in
  walk [] [] items

(* Errors in a [Relation_literal]'s key: each key column that isn't a
   declared column, or else one error per key value that more than one row
   has, in order of first repeat. A literal with no key has no key errors.

   Precondition: every row has one value per declared column, as Lower
   guarantees. *)
let check_relation_literal_key ~(kind : Relation.kind)
    ~(rows : Scalar.value list list) : Typecheck_error.t list =
  let field_names =
    List.map (fun (field : Row.field) -> field.name) kind.row_kind
  in
  let key_names = Relation.primary_key_names kind in
  let unknown_key_names =
    List.filter (fun name -> not (List.mem name field_names)) key_names
  in
  let key_of row =
    let named_values = List.combine field_names row in
    List.map (fun name -> (name, List.assoc name named_values)) key_names
  in
  match (key_names, unknown_key_names) with
  | [], _ -> []
  | _, [] ->
      let add_if_new found key =
        if List.mem key found then found else found @ [ key ]
      in
      let repeated_keys =
        List.fold_left add_if_new []
          (duplicates_in_order (List.map key_of rows))
      in
      List.map (fun key -> Relation_literal_repeated_key { key }) repeated_keys
  | _, unknown ->
      List.map
        (fun column -> Relation_literal_unknown_key_column { column })
        unknown

let check_relation_literal ~kind ~rows =
  check_relation_literal_cells ~kind ~rows
  @ check_relation_literal_key ~kind ~rows

(* Check that storage can key a table of [kind]: by a single [Int64] column.
   A key column named twice counts once, since that is reported as a
   duplicate. An unknown key column is reported elsewhere, so its kind isn't
   checked here. *)
let check_key_storable ~table_name (kind : Relation.kind) :
    Typecheck_error.t list =
  let add_if_new columns column =
    if List.mem column columns then columns else columns @ [ column ]
  in
  let columns =
    List.fold_left add_if_new [] (Relation.primary_key_names kind)
  in
  match columns with
  | [] -> []
  | [ column ] -> (
      match
        List.find_opt
          (fun (field : Row.field) -> field.name = column)
          kind.row_kind
      with
      | None | Some { kind = Int64; _ } -> []
      | Some field ->
          [
            Create_table_unsupported_key_kind
              { table_name; column; kind = field.kind };
          ])
  | columns ->
      (* TODO(composite-pk): accept a composite key once storage can hold
         one. *)
      [ Create_table_composite_key { table_name; columns } ]

let check_new_table_kind ~table_name (kind : Relation.kind) :
    Typecheck_error.t list =
  let field_names =
    List.map (fun (field : Row.field) -> field.name) kind.row_kind
  in
  let no_fields_errors =
    if field_names = [] then [ Create_table_no_fields { table_name } ] else []
  in
  let repeated_column_errors =
    List.map
      (fun column -> Create_table_repeated_column { table_name; column })
      (Row.repeated_bare_names kind.row_kind)
  in
  let primary_key = Relation.primary_key_names kind in
  let no_key_errors =
    if primary_key = [] then [ Create_table_no_key { table_name } ] else []
  in
  (* Skip the PK-membership check when the field list is empty: every PK
     column would trivially be "unknown", which is just noise atop the
     no-fields error. *)
  let primary_key_unknown_errors =
    if field_names = [] then []
    else
      List.filter_map
        (fun column ->
          if List.mem column field_names then None
          else
            Some
              (Create_table_primary_key_unknown_column { table_name; column }))
        primary_key
  in
  let primary_key_duplicate_errors =
    List.map
      (fun column ->
        Create_table_primary_key_duplicate_column { table_name; column })
      (duplicates_in_order primary_key)
  in
  no_fields_errors @ repeated_column_errors @ no_key_errors
  @ primary_key_unknown_errors @ primary_key_duplicate_errors
  @ check_key_storable ~table_name kind
