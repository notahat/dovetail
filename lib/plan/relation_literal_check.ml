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
let check_row ~row_index ~(row_kind : Row.kind) (row : Scalar.value list) :
    Typecheck_error.t list =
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
let check_cells ~(kind : Relation.kind) ~(rows : Scalar.value list list) :
    Typecheck_error.t list =
  List.concat
    (List.mapi
       (fun row_index row -> check_row ~row_index ~row_kind:kind.row_kind row)
       rows)

(* Errors in a [Relation_literal]'s key: each key attribute that isn't a
   declared attribute, or else one error per key value that more than one row
   has, in order of first repeat. A literal with no key has no key errors.

   Precondition: every row has one value per declared attribute, as Lower
   guarantees. *)
let check_key ~(kind : Relation.kind) ~(rows : Scalar.value list list) :
    Typecheck_error.t list =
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

let check ~kind ~rows = check_cells ~kind ~rows @ check_key ~kind ~rows
