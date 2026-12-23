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

(* One error per key value that more than one row of a [Relation_literal] has,
   in order of first repeat. A literal with no key has no key errors. *)
let check_key ~(kind : Relation.kind) ~(rows : Scalar.value list list) :
    Typecheck_error.t list =
  match Relation.key_attributes kind with
  | [] -> []
  | key_attributes ->
      let key_of row =
        List.map
          (fun (position, attribute) ->
            (Row.reference_of_attribute attribute, List.nth row position))
          key_attributes
      in
      List.map
        (fun key -> Relation_literal_repeated_key { key })
        (Repeats.remove (Repeats.find (List.map key_of rows)))

let check ~kind ~rows = check_cells ~kind ~rows @ check_key ~kind ~rows
