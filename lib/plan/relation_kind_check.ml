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
             {
               row_index;
               attribute_name = attribute.name;
               expected = attribute.kind;
             })
      else
        let actual_kind = Scalar.kind_of value in
        Some
          (Relation_literal_kind_mismatch
             {
               row_index;
               attribute_name = attribute.name;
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

(* Errors in a [Relation_literal]'s key: each key attribute that isn't a
   declared attribute, or else one error per key value that more than one row
   has, in order of first repeat. A literal with no key has no key errors.

   Precondition: every row has one value per declared attribute, as Lower
   guarantees. *)
let check_relation_literal_key ~(kind : Relation.kind)
    ~(rows : Scalar.value list list) : Typecheck_error.t list =
  let references = List.map Row.reference_of_attribute kind.row_kind in
  let key_references = Relation.key_references kind in
  let unknown_key_references =
    List.filter
      (fun reference -> not (List.mem reference references))
      key_references
  in
  let key_of row =
    let attribute_values = List.combine references row in
    List.map
      (fun reference -> (reference, List.assoc reference attribute_values))
      key_references
  in
  match (key_references, unknown_key_references) with
  | [], _ -> []
  | _, [] ->
      let repeated_keys =
        Repeats.remove (Repeats.find (List.map key_of rows))
      in
      List.map (fun key -> Relation_literal_repeated_key { key }) repeated_keys
  | _, unknown ->
      List.map
        (fun reference ->
          Relation_literal_unknown_key_attribute
            { attribute_name = Row.attribute_reference_to_string reference })
        unknown

let check_relation_literal ~kind ~rows =
  check_relation_literal_cells ~kind ~rows
  @ check_relation_literal_key ~kind ~rows

(* Check that storage can key a table of [kind]: by a single [Int64] or
   [Uuid] attribute, which can't be optional.
   A key attribute named twice counts once, since that is reported as a
   duplicate. An unknown key attribute is reported elsewhere, so its kind isn't
   checked here. *)
let check_key_storable ~table_name (kind : Relation.kind) :
    Typecheck_error.t list =
  let references = Repeats.remove (Relation.key_references kind) in
  match references with
  | [] -> []
  | [ reference ] -> (
      match
        List.find_opt
          (fun attribute -> Row.reference_of_attribute attribute = reference)
          kind.row_kind
      with
      | None | Some { kind = Int64 | Uuid; _ } -> []
      | Some ({ kind = Optional _; _ } as attribute) ->
          [
            Create_table_optional_key
              {
                table_name;
                attribute_name = Row.attribute_reference_to_string reference;
                kind = attribute.kind;
              };
          ]
      | Some attribute ->
          [
            Create_table_unsupported_key_kind
              {
                table_name;
                attribute_name = Row.attribute_reference_to_string reference;
                kind = attribute.kind;
              };
          ])
  | references ->
      (* TODO(composite-key): accept a composite key once storage can hold
         one. *)
      [
        Create_table_composite_key
          {
            table_name;
            attribute_names =
              List.map Row.attribute_reference_to_string references;
          };
      ]

(* Errors in the kind of a new table, as [check_new_table] lists them. *)
let check_new_table_kind ~table_name (kind : Relation.kind) :
    Typecheck_error.t list =
  let references = List.map Row.reference_of_attribute kind.row_kind in
  let no_attributes_errors =
    if references = [] then [ Create_table_no_attributes { table_name } ]
    else []
  in
  let repeated_attribute_errors =
    List.map
      (fun attribute_name ->
        Create_table_repeated_attribute { table_name; attribute_name })
      (Row.repeated_bare_names kind.row_kind)
  in
  let key_references = Relation.key_references kind in
  let no_key_errors =
    if key_references = [] then [ Create_table_no_key { table_name } ] else []
  in
  (* Skip the key-membership check when the attribute list is empty: every key
     attribute would trivially be "unknown", which is just noise atop the
     no-attributes error. *)
  let key_unknown_errors =
    if references = [] then []
    else
      List.filter_map
        (fun reference ->
          if List.mem reference references then None
          else
            Some
              (Create_table_unknown_key_attribute
                 {
                   table_name;
                   attribute_name = Row.attribute_reference_to_string reference;
                 }))
        key_references
  in
  let key_duplicate_errors =
    List.map
      (fun reference ->
        Create_table_repeated_key_attribute
          {
            table_name;
            attribute_name = Row.attribute_reference_to_string reference;
          })
      (Repeats.find key_references)
  in
  no_attributes_errors @ repeated_attribute_errors @ no_key_errors
  @ key_unknown_errors @ key_duplicate_errors
  @ check_key_storable ~table_name kind

(* Check that the attribute a new table is to generate, if any, is one of
   [row_kind]'s, of a kind that can be generated. A table's attributes never
   share a bare name, so that's enough to find it by. *)
let check_generated_attribute ~table_name ~generated_attribute
    (row_kind : Row.kind) : Typecheck_error.t list =
  match generated_attribute with
  | None -> []
  | Some attribute_name -> (
      match
        List.find_opt
          (fun (attribute : Row.attribute) -> attribute.name = attribute_name)
          row_kind
      with
      | None ->
          [
            Create_table_unknown_generated_attribute
              { table_name; attribute_name };
          ]
      | Some { kind = Uuid; _ } -> []
      | Some { kind = Int64 | String | Bool | Optional _; _ } ->
          [
            Create_table_unsupported_generated_kind
              { table_name; attribute_name };
          ])

let check_new_table ~table_name
    ({ kind; generated_attribute } : Table_declaration.t) =
  check_new_table_kind ~table_name kind
  @ check_generated_attribute ~table_name ~generated_attribute kind.row_kind
