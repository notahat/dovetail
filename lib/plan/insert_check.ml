open Dovetail_core
open Typecheck_error

(* Symmetric difference of [expected] and [actual] as two lists: the names
   in [expected] but not in [actual] and the names in [actual] but not in
   [expected]. Each result preserves the order of its source list. *)
let symmetric_difference ~expected ~actual =
  let missing = List.filter (fun name -> not (List.mem name actual)) expected in
  let extra = List.filter (fun name -> not (List.mem name expected)) actual in
  (missing, extra)

(* Check that no two of [source_row_kind]'s attributes share a bare name, since
   insert matches attributes by bare name. Emits one [Insert_repeated_attribute]
   per repeated name. *)
let check_repeated_attributes ~table_name ~(source_row_kind : Row.kind) :
    Typecheck_error.t list =
  List.map
    (fun attribute_name ->
      Insert_repeated_attribute { table_name; attribute_name })
    (Row.repeated_bare_names source_row_kind)

(* Check that [source_row_kind]'s bare names are a permutation of the
   target's, except that it may leave out the attribute the target
   generates. Emits a single [Insert_attribute_mismatch] carrying both
   halves of the symmetric difference, so the renderer can produce one
   combined message rather than splitting the report into two passes. *)
let check_attributes ~table_name ~(target : Table_declaration.t)
    ~(source_row_kind : Row.kind) : Typecheck_error.t list =
  let target_attribute_names =
    List.map
      (fun (attribute : Row.attribute) -> attribute.name)
      target.kind.row_kind
  in
  let source_attribute_names =
    List.map (fun (attribute : Row.attribute) -> attribute.name) source_row_kind
  in
  let absent, extra =
    symmetric_difference ~expected:target_attribute_names
      ~actual:source_attribute_names
  in
  let missing =
    List.filter (fun name -> target.generated_attribute <> Some name) absent
  in
  if missing = [] && extra = [] then []
  else [ Insert_attribute_mismatch { table_name; missing; extra } ]

(* What a source supplies for one attribute: values of a kind, or, from a row
   literal, one value. A row literal's [none] has no kind of its own, so its
   value is checked against the attribute instead. *)
type supplied = Values_of_kind of Scalar.kind | Value of Scalar.value

(* The error for supplying [supplied] to the attribute [attribute_name], of kind [expected], or
   [None] when it fits. *)
let check_supplied ~table_name ~attribute_name ~expected supplied =
  match supplied with
  | Values_of_kind actual when Scalar.accepts ~expected actual -> None
  | Value value when Scalar.fits ~expected value -> None
  | Value Scalar.None ->
      Some (Insert_unexpected_none { table_name; attribute_name; expected })
  | Values_of_kind actual ->
      Some
        (Insert_kind_mismatch { table_name; attribute_name; expected; actual })
  | Value value ->
      Some
        (Insert_kind_mismatch
           {
             table_name;
             attribute_name;
             expected;
             actual = Scalar.kind_of value;
           })

(* Check that what [supplied] gives each attribute, named by bare name, fits
   the target attribute with the same bare name. Emits one error per
   mismatching attribute, in source row-order.

   Precondition: attribute names have already agreed via [check_attributes], so
   every source attribute has a matching target attribute. *)
let check_value_kinds ~table_name ~(target_kind : Relation.kind)
    (supplied : (string * supplied) list) : Typecheck_error.t list =
  List.filter_map
    (fun (attribute_name, supplied) ->
      let target_attribute =
        List.find
          (fun (attribute : Row.attribute) -> attribute.name = attribute_name)
          target_kind.row_kind
      in
      check_supplied ~table_name ~attribute_name ~expected:target_attribute.kind
        supplied)
    supplied

(* Errors from matching [source_row_kind] against [target]'s row kind by
   bare name, qualifiers ignored: repeated bare names first, then the attribute set,
   then per-attribute kinds. Each check runs only when the one before it
   passed, since comparing mismatched names produces noise. *)
let check_source_attributes ~table_name ~(target : Table_declaration.t)
    ~source_row_kind ~supplied =
  let repeated_errors =
    check_repeated_attributes ~table_name ~source_row_kind
  in
  if repeated_errors <> [] then repeated_errors
  else
    let attribute_errors =
      check_attributes ~table_name ~target ~source_row_kind
    in
    if attribute_errors <> [] then attribute_errors
    else check_value_kinds ~table_name ~target_kind:target.kind supplied

let check ~(schema : Schema.t) ~table_name ~(source : Logical.t)
    ~is_source_clean : Typecheck_error.t list =
  match Schema.find_declaration schema table_name with
  | None -> [ Insert_unknown_table { table_name } ]
  | Some _ when not is_source_clean -> []
  | Some target -> (
      let check_source_row_kind (source_row_kind : Row.kind) =
        let supplied =
          match source with
          | Row_literal { attribute_values } ->
              List.map
                (fun ((reference : Row.attribute_reference), value) ->
                  (reference.name, Value value))
                attribute_values
          | _ ->
              List.map
                (fun (attribute : Row.attribute) ->
                  (attribute.name, Values_of_kind attribute.kind))
                source_row_kind
        in
        check_source_attributes ~table_name ~target ~source_row_kind ~supplied
      in
      match Plan_kind.term_kind_of ~schema source with
      | Relation source_kind -> check_source_row_kind source_kind.row_kind
      | Row source_row_kind -> check_source_row_kind source_row_kind
      | Scalar _ | Kind _ -> [])
